import Foundation

/// What the group chat draws, in order: day lines, the "New" line, the rows (each knowing whether it starts or ends
/// its author's run, for the name and the face; back-to-back events folded into one line), his messages on their
/// way, and a working line per busy agent.
@available(iOS 16.0, *)
enum PaiGroupItems {
    /// Where a row sits in its author's run of rows: the name shows on the first, the face on the last.
    struct Place: Equatable {
        var first = true
        var last = true
    }

    enum Item: Identifiable, Equatable {
        case day(Date)
        case newLine
        case row(PaiLogMessage, Place)
        case events([PaiLogMessage])
        case pending(PaiGroupStore.Pending)
        case working(String, PaiGroupStore.Turn)

        static func rowId(_ id: Int) -> String { "r:\(id)" }

        var id: String {
            switch self {
            case let .day(date): return "d:\(Int(date.timeIntervalSince1970))"
            case .newLine: return "new"
            case let .row(row, _): return Self.rowId(row.id)
            case let .events(rows): return "e:\(rows.first?.id ?? 0)"
            case let .pending(message): return "p:\(message.id)"
            case let .working(slug, _): return "w:\(slug)"
            }
        }

        /// His own: drawn on the right.
        var isMine: Bool {
            switch self {
            case let .row(row, _): return row.from == "user"
            case .pending: return true
            default: return false
            }
        }
    }

    static func build(rows: [PaiLogMessage], pending: [PaiGroupStore.Pending], working: [String: PaiGroupStore.Turn], agents: [PaiAgent], newSince: [String: Double]?) -> [Item] {
        var items: [Item] = []
        let calendar = Calendar.current
        var lastDay: Date?
        var placedNew = false
        var events: [PaiLogMessage] = []
        let closeEvents = {
            if events.count == 1 { items.append(.row(events[0], Place())) }
            if events.count > 1 { items.append(.events(events)) }
            events = []
        }
        for (index, row) in rows.enumerated() {
            let day = calendar.startOfDay(for: row.date)
            if day != lastDay {
                closeEvents()
                items.append(.day(day))
                lastDay = day
            }
            if isEvent(row) {
                events.append(row)
                continue
            }
            closeEvents()
            if !placedNew, let newSince, row.to == "user", row.kind == "chat" || row.kind == "report", let mark = newSince["chat:\(row.from)"], row.createdAt > mark {
                items.append(.newLine)
                placedNew = true
            }
            let previous = index > 0 ? rows[index - 1] : nil
            let next = index + 1 < rows.count ? rows[index + 1] : nil
            let place = Place(first: !continues(previous, row), last: !continues(row, next))
            items.append(.row(row, place))
        }
        closeEvents()
        items += pending.map { .pending($0) }
        let busy = Set(working.keys).union(agents.filter { PaiExpected.isExpected($0.slug) }.map(\.slug))
        for slug in busy.sorted() {
            items.append(.working(slug, working[slug] ?? PaiGroupStore.Turn()))
        }
        return items
    }

    /// Whether `next` carries on `row`'s run: the same author, plain words, the same day, within five minutes.
    private static func continues(_ row: PaiLogMessage?, _ next: PaiLogMessage?) -> Bool {
        guard let row, let next, row.from == next.from, isWords(row), isWords(next) else { return false }
        return Calendar.current.isDate(row.date, inSameDayAs: next.date) && next.createdAt - row.createdAt < 5 * 60 * 1000
    }

    /// An event drawn as a quiet line; a call's end draws as its card.
    static func isEvent(_ row: PaiLogMessage) -> Bool {
        row.kind == "event" && row.meta.event != "call.ended"
    }

    private static func isWords(_ row: PaiLogMessage) -> Bool {
        row.kind != "event" && row.kind != "ask" && row.meta.card?.view == nil && row.meta.draftId == nil
    }
}

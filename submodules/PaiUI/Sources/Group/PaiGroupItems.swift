import Foundation

/// What the group chat draws, in order: day lines, the "New" line, the rows (each knowing whether it starts or ends
/// its author's run, for the name, the face and the bubble's tail; back-to-back events folded into one line), his
/// messages on their way, and a working line per busy agent shown.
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
        case pending(PaiOutbox.Message, Place)
        case working(String, PaiGroupStore.Turn)

        static func rowId(_ id: Int) -> String { "r:\(id)" }

        var id: String {
            switch self {
            case let .day(date): return "d:\(Int(date.timeIntervalSince1970))"
            case .newLine: return "new"
            case let .row(row, _): return Self.rowId(row.id)
            case let .events(rows): return "e:\(rows.first?.id ?? 0)"
            case let .pending(message, _): return "p:\(message.id)"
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

        /// His row, as opposed to his message still on its way.
        var isMineRow: Bool {
            if case let .row(row, _) = self { return row.from == "user" }
            return false
        }

        /// Whether it came live while the chat is open: his message on its way, a working line, or a row (an events
        /// line by its first) among the ones that arrived.
        func isLive(arrived: Set<Int>) -> Bool {
            switch self {
            case .pending, .working: return true
            case let .row(row, _): return arrived.contains(row.id)
            case let .events(rows): return rows.first.map { arrived.contains($0.id) } ?? false
            case .day, .newLine: return false
            }
        }
    }

    static func build(rows: [PaiLogMessage], pending: [PaiOutbox.Message], busy: [(slug: String, turn: PaiGroupStore.Turn)], newSince: [String: Double]?) -> [Item] {
        // Filter before grouping so a migrated recording leaves no day divider or avatar behind.
        let rows = rows.filter { $0.meta.callStored?.hasPrefix("telegram::call:") != true }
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
            // An agent with no read mark yet counts from the start, as its unread count does (`PaiGroupStore.unread`).
            if !placedNew, let newSince, row.to == "user", row.kind == "chat" || row.kind == "report", row.createdAt > (newSince["chat:\(row.from)"] ?? 0) {
                items.append(.newLine)
                placedNew = true
            }
            let previous = index > 0 ? rows[index - 1] : nil
            let next = index + 1 < rows.count ? rows[index + 1] : nil
            let place = Place(first: !continues(previous, row), last: !continues(row, next))
            items.append(.row(row, place))
        }
        closeEvents()
        // His messages on their way carry on his run: the tail moves to the last of them.
        var carriesRun = false
        if !pending.isEmpty, case let .row(row, place)? = items.last, row.from == "user" {
            items[items.count - 1] = .row(row, Place(first: place.first, last: false))
            carriesRun = true
        }
        items += pending.enumerated().map { .pending($1, Place(first: $0 == 0 && !carriesRun, last: $0 == pending.count - 1)) }
        items += busy.map { .working($0.slug, $0.turn) }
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

    /// Plain words, as opposed to an event, an ask, a run or a draft.
    static func isWords(_ row: PaiLogMessage) -> Bool {
        row.kind != "event" && row.kind != "ask" && row.meta.run == nil && row.meta.draftId == nil
    }
}

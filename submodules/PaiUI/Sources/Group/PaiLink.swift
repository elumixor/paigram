import Foundation

/// A pai web address that opens the group chat (docs/message-links.md in pai): a message `/t/<thread>?msg=<id>` (also
/// `/?msg=<id>`), a card `/ask/<n>` or `/draft/<n>`, an agent's chat `/a/<slug>`, and the group chat's agents
/// `/?selected=<slug>;<slug>`. A universal link lands here (`ApplicationContext.openUrl`), and so does a tap on such a
/// link inside the group chat, which scrolls in place.
public struct PaiLink: Equatable {
    /// The row a link opens onto: a message by its id, or the card of an ask or a draft.
    public enum Spot: Equatable {
        case message(Int)
        case ask(Int)
        case draft(Int)

        /// Whether the row is this spot: the message itself, or the row that draws the card (not its notices or answers).
        func matches(_ row: PaiLogMessage) -> Bool {
            switch self {
            case let .message(id): return row.id == id
            case let .ask(id): return row.meta.askId == id && row.kind != "notice" && row.kind != "answer"
            case let .draft(id): return row.meta.draftId == id
            }
        }
    }

    /// The agents to show; none keeps his chips (or widens them for a spot, `PaiGroupStore.opening`).
    public let agents: [String]
    public let spot: Spot?

    private static let selectedSeparator: Character = ";"

    public init(agents: [String], spot: Spot?) {
        self.agents = agents
        self.spot = spot
    }

    public init?(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = components.host?.lowercased(),
              Self.hosts.contains(host) else { return nil }
        let query = { (name: String) in components.queryItems?.first(where: { $0.name == name })?.value }
        let parts = components.path.split(separator: "/").map(String.init)
        let agents = (query("selected") ?? "").split(separator: Self.selectedSeparator).map(String.init).filter { !$0.isEmpty }
        let message = query("msg").flatMap { Int($0) }
        switch (parts.first ?? "", parts.count) {
        case (_, 0) where message != nil || !agents.isEmpty:
            self.init(agents: agents, spot: message.map(Spot.message))
        case ("t", 2) where message != nil:
            self.init(agents: agents, spot: message.map(Spot.message))
        case ("ask", 2):
            guard let id = Int(parts[1]) else { return nil }
            self.init(agents: [], spot: .ask(id))
        case ("draft", 2):
            guard let id = Int(parts[1]) else { return nil }
            self.init(agents: [], spot: .draft(id))
        case ("a", 2):
            self.init(agents: [Self.slug(segment: parts[1])], spot: nil)
        default:
            return nil
        }
    }

    /// An agent's address segment without the uid an old address carries (`nora-3f9a01c2` is nora, pai's `uidOfSegment`).
    private static func slug(segment: String) -> String {
        guard let dash = segment.lastIndex(of: "-") else { return segment }
        let uid = segment[segment.index(after: dash)...]
        let isUid = uid.count == 8 && uid.allSatisfy { $0.isHexDigit && !$0.isUppercase }
        return isUid ? String(segment[..<dash]) : segment
    }

    private static let hosts: Set<String> = Set([PaiSecrets.baseURL, PaiPill.paiBase].compactMap { URL(string: $0)?.host?.lowercased() })
}

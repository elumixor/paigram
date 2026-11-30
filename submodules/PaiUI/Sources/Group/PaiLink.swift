import Foundation

/// A pai web address that opens the group chat (docs/message-links.md in pai): a message `/t/<thread>?msg=<id>` (also
/// `/?msg=<id>`), and the group chat's agents `/?selected=<slug>;<slug>`. A universal link lands here
/// (`ApplicationContext.openUrl`), and so does a tap on such a link inside the group chat, which scrolls in place.
public struct PaiLink: Equatable {
    /// The agents to show; none keeps his chips (or widens them for a message, `PaiGroupStore.opening`).
    public let agents: [String]
    public let message: Int?

    private static let selectedSeparator: Character = ";"

    public init(agents: [String], message: Int?) {
        self.agents = agents
        self.message = message
    }

    public init?(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = components.host?.lowercased(),
              Self.hosts.contains(host) else { return nil }
        let query = { (name: String) in components.queryItems?.first(where: { $0.name == name })?.value }
        let parts = components.path.split(separator: "/")
        let agents = (query("selected") ?? "").split(separator: Self.selectedSeparator).map(String.init).filter { !$0.isEmpty }
        let message = query("msg").flatMap { Int($0) }
        let isGroup = parts.isEmpty && (message != nil || !agents.isEmpty)
        let isThread = parts.count == 2 && parts[0] == "t" && message != nil
        guard isGroup || isThread else { return nil }
        self.agents = agents
        self.message = message
    }

    private static let hosts: Set<String> = Set([PaiSecrets.baseURL, PaiPill.paiBase].compactMap { URL(string: $0)?.host?.lowercased() })
}

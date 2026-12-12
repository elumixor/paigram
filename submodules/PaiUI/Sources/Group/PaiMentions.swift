import Foundation

/// Agents and their threads named with `@` in the group chat's composer, as on the web: the word being typed after `@`
/// offers the open agents it matches, then their open threads (`PaiAgent.projects`); a pick writes `@Name `. On send
/// each `@Name` of an agent becomes its People link (drawn as its pill) and the agent joins the ones the message goes to
/// (`showing`, each of them acts on it); each `@Title` of a thread becomes its Keep page link, and the box sends a
/// message naming a thread into it, its agent acting (pai's `scope-projects.mentioned`).
enum PaiMentions {
    static let maxSuggestions = 5
    static let maxThreads = 6
    private static let peopleBase = "https://people.desk.atmagaming.com/p/"
    private static let keepBase = "\(PaiPill.keepBase)/p/"

    /// An open agent's open thread.
    struct Thread: Equatable {
        let id: String
        let title: String
        let agent: PaiAgent
    }

    /// What `@` offers.
    enum Item: Equatable, Identifiable {
        case agent(PaiAgent)
        case thread(Thread)

        var id: String {
            switch self {
            case .agent(let agent): return "agent:\(agent.slug)"
            case .thread(let thread): return "project:\(thread.id)"
            }
        }

        /// What a pick writes after the `@`.
        var name: String {
            switch self {
            case .agent(let agent): return agent.name
            case .thread(let thread): return thread.title
            }
        }
    }

    /// What follows the `@` that starts the last word, nil when the last word starts with none.
    static func query(in text: String) -> String? {
        guard let word = text.components(separatedBy: .whitespacesAndNewlines).last, word.first == "@" else { return nil }
        return String(word.dropFirst())
    }

    /// The open agents whose name or slug the query starts, then those it is inside of.
    static func suggestions(for query: String, among agents: [PaiAgent]) -> [PaiAgent] {
        let open = agents.filter { !$0.isClosed }
        guard !query.isEmpty else { return Array(open.prefix(maxSuggestions)) }
        let starts = open.filter { $0.name.lowercased().hasPrefix(query.lowercased()) || $0.slug.hasPrefix(query.lowercased()) }
        let inside = open.filter { !starts.contains($0) && $0.name.localizedCaseInsensitiveContains(query) }
        return Array((starts + inside).prefix(maxSuggestions))
    }

    /// The open agents' open threads.
    static func threads(among agents: [PaiAgent]) -> [Thread] {
        agents.filter { !$0.isClosed }.flatMap { agent in
            (agent.projects ?? []).filter(\.active).map { Thread(id: $0.id, title: $0.title, agent: agent) }
        }
    }

    /// The threads whose title the query starts, then those whose title or agent's name it is inside of.
    static func threadSuggestions(for query: String, among agents: [PaiAgent]) -> [Thread] {
        let all = threads(among: agents)
        guard !query.isEmpty else { return Array(all.prefix(maxThreads)) }
        let starts = all.filter { $0.title.lowercased().hasPrefix(query.lowercased()) }
        let inside = all.filter { !starts.contains($0) && ($0.title.localizedCaseInsensitiveContains(query) || $0.agent.name.localizedCaseInsensitiveContains(query)) }
        return Array((starts + inside).prefix(maxThreads))
    }

    /// Everything `@` offers for the query: agents, then threads.
    static func items(for query: String, among agents: [PaiAgent]) -> [Item] {
        suggestions(for: query, among: agents).map(Item.agent) + threadSuggestions(for: query, among: agents).map(Item.thread)
    }

    /// The text with the `@word` being typed replaced by the agent's name.
    static func complete(_ text: String, with agent: PaiAgent) -> String {
        complete(text, with: .agent(agent))
    }

    /// The text with the `@word` being typed replaced by the pick's name.
    static func complete(_ text: String, with item: Item) -> String {
        guard let query = query(in: text) else { return text }
        return String(text.dropLast(query.count + 1)) + "@\(item.name) "
    }

    /// The words as sent: each `@Title` of an open thread as its Keep page link, each `@Name` of an agent with a People
    /// page as its link, and the agents named. Longer names first, so a thread called after its agent stays the thread.
    static func resolve(_ text: String, among agents: [PaiAgent]) -> (text: String, agents: [String]) {
        var result = text
        var named: [String] = []
        let links: [(name: String, link: String, agent: String?)] =
            threads(among: agents).map { ($0.title, "[#\($0.title)](\(keepBase)\($0.id))", nil) }
            + agents.compactMap { agent in agent.personId.map { (agent.name, "[\(agent.name)](\(peopleBase)\($0))", agent.slug) } }
        for entry in links.sorted(by: { $0.name.count > $1.name.count }) {
            // The name is escaped, so the pattern always compiles.
            let regex = try! NSRegularExpression(pattern: "(?<![\\w\\[])@\(NSRegularExpression.escapedPattern(for: entry.name))(?!\\w)", options: .caseInsensitive)
            let range = NSRange(result.startIndex..., in: result)
            guard regex.firstMatch(in: result, range: range) != nil else { continue }
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: NSRegularExpression.escapedTemplate(for: entry.link))
            if let agent = entry.agent { named.append(agent) }
        }
        return (result, named)
    }
}

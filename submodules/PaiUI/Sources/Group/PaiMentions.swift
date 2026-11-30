import Foundation

/// Agents named with `@` in the group chat's composer, as on the web: the word being typed after `@` offers the open
/// agents it matches, a pick writes `@Name `, and on send each `@Name` becomes the agent's People link (drawn as its
/// pill) and the agent joins the ones the message goes to (`showing`, each of them acts on it).
enum PaiMentions {
    static let maxSuggestions = 5
    private static let peopleBase = "https://people.desk.atmagaming.com/p/"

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

    /// The text with the `@word` being typed replaced by the agent's name.
    static func complete(_ text: String, with agent: PaiAgent) -> String {
        guard let query = query(in: text) else { return text }
        return String(text.dropLast(query.count + 1)) + "@\(agent.name) "
    }

    /// The words as sent: each `@Name` of an agent with a People page as its link, and the agents named.
    static func resolve(_ text: String, among agents: [PaiAgent]) -> (text: String, agents: [String]) {
        var result = text
        var named: [String] = []
        let linked = agents.compactMap { agent in agent.personId.map { (agent: agent, person: $0) } }
        for (agent, person) in linked.sorted(by: { $0.agent.name.count > $1.agent.name.count }) {
            // The name is escaped, so the pattern always compiles.
            let regex = try! NSRegularExpression(pattern: "(?<![\\w\\[])@\(NSRegularExpression.escapedPattern(for: agent.name))(?!\\w)", options: .caseInsensitive)
            let range = NSRange(result.startIndex..., in: result)
            guard regex.firstMatch(in: result, range: range) != nil else { continue }
            let link = "[\(agent.name)](\(peopleBase)\(person))"
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: NSRegularExpression.escapedTemplate(for: link))
            named.append(agent.slug)
        }
        return (result, named)
    }
}

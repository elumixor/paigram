import Foundation

/// One line that says what a turn did, the way a person would put it.
public enum PaiToolSummary {
    /// One tool call: its name and the one-line summary pai gives it (`session.tool`'s `summary`).
    public struct Tool: Equatable {
        public let name: String
        public let detail: String?

        public init(name: String, detail: String?) {
            self.name = name
            self.detail = detail
        }
    }

    private enum Group: Int, CaseIterable {
        case commands, filesRead, filesChanged, codeSearch, webSearch, pagesRead, agents, housekeeping, other

        func phrase(_ n: Int) -> String {
            switch self {
            case .commands: return n == 1 ? "ran a command" : "ran \(n) commands"
            case .filesRead: return n == 1 ? "read a file" : "read \(n) files"
            case .filesChanged: return n == 1 ? "changed a file" : "changed \(n) files"
            case .codeSearch: return "searched the code"
            case .webSearch: return "searched the web"
            case .pagesRead: return n == 1 ? "read a page" : "read \(n) pages"
            case .agents: return n == 1 ? "ran an agent" : "ran \(n) agents"
            case .housekeeping: return n == 1 ? "updated its own setup" : "made \(n) changes to its own setup"
            case .other: return n == 1 ? "used a tool" : "used \(n) tools"
            }
        }
    }

    /// Tools pai uses on itself rather than on the user's behalf: memory, staff (agents, routines), its task list.
    private static let housekeepingMcpTools: Set<String> = [
        "mcp__pai__create_agent", "mcp__pai__close_agent", "mcp__pai__configure_agent", "mcp__pai__spawn_subagent",
        "mcp__pai__routine_add", "mcp__pai__routine_update", "mcp__pai__routine_remove",
        "mcp__pai__task_add", "mcp__pai__task_update",
        "mcp__pai__set_quiet_hours", "mcp__pai__mute", "mcp__pai__set_pin",
    ]

    /// Whether a tool call is pai tending itself (memory, staff, routines, its task list) rather than the task at hand.
    public static func isHousekeeping(_ tool: Tool) -> Bool {
        if housekeepingMcpTools.contains(tool.name) { return true }
        if tool.name == "Write" || tool.name == "Edit", let detail = tool.detail, detail.localizedCaseInsensitiveContains("/memory/") { return true }
        return false
    }

    /// `send_to_thread`'s target, when its own summary (`"<server:name> <first string argument>"`, see
    /// `summarizeTool` in `pai/src/domain/session.ts`) parses as one: a thread's short id is six lowercase hex
    /// characters.
    public static func followUpTarget(_ tool: Tool) -> String? {
        guard tool.name.hasSuffix("__send_to_thread"), let detail = tool.detail else { return nil }
        let parts = detail.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, parts[1].range(of: "^[0-9a-f]{6}$", options: .regularExpression) != nil else { return nil }
        return String(parts[1])
    }

    private static func group(_ tool: Tool) -> Group {
        if isHousekeeping(tool) { return .housekeeping }
        switch tool.name {
        case "Bash": return .commands
        case "Read": return .filesRead
        case "Edit", "Write", "NotebookEdit": return .filesChanged
        case "Grep", "Glob": return .codeSearch
        case "WebSearch": return .webSearch
        case "WebFetch": return .pagesRead
        case "Agent", "Task": return .agents
        default: return .other
        }
    }

    public static func line(_ tools: [Tool]) -> String {
        if tools.count == 1, let shortId = followUpTarget(tools[0]) { return "Sent more work to \(shortId)" }
        var counts: [Group: Int] = [:]
        for tool in tools { counts[group(tool), default: 0] += 1 }
        let parts = Group.allCases.compactMap { g in counts[g].map { g.phrase($0) } }
        guard let first = parts.first else { return "" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
    }

    /// The SF Symbol for a tool row.
    public static func symbol(_ tool: Tool) -> String {
        switch group(tool) {
        case .commands: return "terminal"
        case .filesRead: return "doc.text"
        case .filesChanged: return "pencil.line"
        case .codeSearch: return "magnifyingglass"
        case .webSearch: return "globe"
        case .pagesRead: return "doc.richtext"
        case .agents: return "person.2"
        case .housekeeping: return "gearshape.2.fill"
        case .other: return followUpTarget(tool) != nil ? "paperplane.fill" : "puzzlepiece"
        }
    }

    /// What a row says: the detail without the tool name repeated.
    public static func title(_ tool: Tool) -> String {
        if let shortId = followUpTarget(tool) { return "Sent more work to \(shortId)" }
        guard let detail = tool.detail, !detail.isEmpty else { return tool.name }
        if detail.hasPrefix(tool.name + " ") { return String(detail.dropFirst(tool.name.count + 1)) }
        return detail
    }
}

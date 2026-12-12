import Foundation
import PaiGlance

/// What the daemon reports about one thread (`Session.summary()` / `/tasks.recent`).
public struct PaiSession: Codable, Identifiable, Equatable {
    public enum State: String, Codable {
        case starting, idle, busy, dead, detached
        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = State(rawValue: raw) ?? .dead
        }
    }

    public let sessionId: String
    public let shortId: String
    public let kind: String
    public let title: String
    public let project: String?
    public let state: State
    public let lastActivity: Double
    public let costUsd: Double?
    public let turns: Int?
    public let model: String?
    public let waiting: Bool?
    public let parent: String?

    public var id: String { sessionId }
    public var isWaiting: Bool { waiting ?? false }
    public var isRunning: Bool { state == .busy || state == .starting }
}

public struct PaiTasks: Decodable {
    public let live: [PaiSession]
    public let recent: [PaiSession]
    /// The task list; a daemon from before it had one sends none.
    public let items: [PaiTaskItem]?
}

/// One task on the user's list (`GET /tasks`): who owns it, where it stands, what is next.
public struct PaiTaskItem: Codable, Identifiable, Equatable {
    public let id: Int
    public var title: String
    public let parentId: Int?
    public var owner: String
    /// inbox, active, waiting_user, waiting_other, scheduled, done, dropped.
    public var status: String
    public var nextAction: String?
    public var due: String?
    public let source: String?
    public var notes: String?
    public let createdAt: Double
    public var updatedAt: Double

    public var isOpen: Bool { status != "done" && status != "dropped" }
    public var isOverdue: Bool {
        guard let due, isOpen else { return false }
        return due < String(ISO8601DateFormatter().string(from: Date()).prefix(10))
    }
}

/// Something waiting on the user (`GET /needs`): an agent's ask or a session's open question, answered alike.
public struct PaiNeed: Codable, Identifiable, Equatable {
    /// "ask", "question" or "card" (a draft, or a run's step waiting on him: id `run:<run>:<step>`).
    public let kind: String
    public let id: String
    public let askId: Int?
    /// The draft or the run's row it is, when it is one.
    public let draftId: Int?
    public let messageId: Int?
    public let session: String?
    /// The agent asking, when it is one: its row in the tree shows that it waits on the user.
    public let agent: String?
    public let from: String
    public let question: String
    public let options: [String]
    public let freeText: Bool?
    public let priority: String?
    /// The first link in its text, when there is one: the card opens it instead of making the user copy it out.
    public let link: String?
    public let createdAt: Double

    public var url: URL? { link.flatMap(URL.init(string:)) }
    /// Whether it is a row in the group chat's Pending view (an ask, a draft, a run's step); a paused agent or a session's
    /// question is none.
    public var hasRow: Bool { askId != nil || draftId != nil || messageId != nil }
}

/// A message an agent wrote for the user to send (`GET /drafts`): a WhatsApp or an email, held until he sends or drops it.
public struct PaiDraft: Codable, Identifiable, Equatable {
    public struct Fields: Codable, Equatable {
        public let body: String?
        public let to: String?
        public let subject: String?
        public let account: String?
    }

    /// A message of the email thread a reply answers: who sent it, when (ms since 1970) and its words as plain text.
    public struct ThreadMessage: Codable, Equatable {
        public let from: String
        public let at: Double
        public let text: String
    }

    public let id: Int
    public let agent: String?
    /// "email", "telegram", "whatsapp", "linkedin" or "post".
    public let channel: String
    public let fields: Fields
    /// "pending" until sent or discarded.
    public let status: String
    public let note: String?
    /// The thread an email reply answers, oldest first; absent (older daemons) or empty for everything else.
    public let thread: [ThreadMessage]?

    public var isPending: Bool { status == "pending" }
    public var threadMessages: [ThreadMessage] { thread ?? [] }
}

/// A routine (`GET /routines`): a schedule or an event, and what it does then.
public struct PaiRoutine: Codable, Identifiable, Equatable {
    public let id: Int
    public let name: String
    public let event: String
    public let schedule: String
    /// notify, turn, wake, triage, task.
    public let action: String
    public let agent: String
    public let template: String
    public let owner: String
    public var enabled: Bool
    public let runs: Int?
    public let lastRun: Double?

    public var isScheduled: Bool { !schedule.isEmpty }
}

/// One event of the SSE stream; `payload` is decoded per `kind` by the consumer.
public struct PaiEvent: Decodable {
    /// First on every (re)connect of the stream: a client catches up on what it missed while away.
    public static let hello = "hello"

    public let kind: String
    public let sessionId: String?
    public let payload: JSONValue
    public let ts: Double?
}

/// A minimal JSON tree, enough to pick fields out of event payloads.
public enum JSONValue: Decodable, Equatable {
    case string(String), number(Double), bool(Bool), null
    case array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }
    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var double: Double? { if case .number(let n) = self { return n }; return nil }
    public var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    public var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }

    /// Re-encodes a subtree so typed models can be decoded from it.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(self))
    }
}

extension JSONValue: Encodable {
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

/// One thing a session is given: an instruction, a memory file, a skill, or an MCP server with its tools.
public struct PaiContextItem: Decodable, Identifiable {
    public let kind: String
    public let name: String
    public let description: String
    public let source: String
    public let editable: Bool
    public let surfaces: [String]
    public let project: String?
    public let body: String?
    public let tools: [Tool]?
    public var id: String { "\(kind)/\(name)/\(project ?? "")" }

    public struct Tool: Decodable, Identifiable {
        public let name: String
        public let description: String?
        public var id: String { name }
    }
    /// A tool server's body is one tool a line.
    public var lines: [String] { (body ?? "").split(separator: "\n").map(String.init).filter { !$0.isEmpty } }
}

public struct PaiContext: Decodable {
    public struct Session: Decodable {
        public let kind: String
        public let model: String
        public let at: String
    }
    public let items: [PaiContextItem]
    public let sessions: [Session]?
}

public struct PaiUsageWindow: Codable, Identifiable, Equatable {
    public let name: String
    public let percent: Double
    public let resetsAt: String?
    public let length: Double
    public var id: String { name }

    /// The daemon passes microseconds ("…:00.351927+00:00"), which ISO8601DateFormatter does not read; they go first.
    public var resetDate: Date? {
        guard let raw = resetsAt else { return nil }
        let trimmed = raw.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: trimmed)
    }

    /// Time to the reset, short: "2h14", "45m", "3d".
    public var resetsIn: String? {
        guard let date = resetDate else { return nil }
        let seconds = Int(date.timeIntervalSinceNow)
        guard seconds > 0 else { return nil }
        if seconds < 3600 { return "\(max(1, seconds / 60))m" }
        if seconds < 86_400 { return String(format: "%dh%02d", seconds / 3600, seconds % 3600 / 60) }
        return "\(seconds / 86_400)d\(seconds % 86_400 / 3600 > 0 ? "\(seconds % 86_400 / 3600)h" : "")"
    }
}

public struct PaiUsage: Codable, Equatable {
    public let windows: [PaiUsageWindow]
    public let costUsd: Double?
    public let error: String?
    public let via: String?
    /// Work the box holds back near the weekly limit; nil when nothing is held or the box is too old to say.
    public var hold: PaiGlance.Hold? = nil

    /// The muted line under the meter, nil when nothing is held.
    public var holdLine: String? { hold?.line() }

    /// The window that runs out first: the session one, unless a weekly one is further along.
    public var limiting: PaiUsageWindow? {
        guard let session = windows.first else { return nil }
        return windows.dropFirst().filter { $0.percent > session.percent }.max { $0.percent < $1.percent } ?? session
    }
}

public struct PaiHealth: Decodable {
    public struct Host: Decodable {
        public let hostname: String
        public let publicUrl: String?
    }
    public let version: String
    public let uptime: Double
    public let host: Host
}

/// pai or one of its agents, from `GET /agents`: where it sits in the tree, what it is doing, what it spent today.
public struct PaiAgent: Codable, Identifiable, Equatable {
    public let slug: String
    public let name: String
    /// root, sub.
    public let kind: String
    public let parent: String?
    public let brief: String?
    /// idle, queued, working, waiting, closed.
    public let status: String?
    public let costUsd: Double?
    public let lastActive: Double?
    public let openTasks: Int?
    /// Its session now, when it has one: pai's tells whether pai itself is mid-turn.
    public var session: SessionState? = nil
    /// Portrait, public (`/avatars/` needs no token); nil draws initials.
    public var avatar: String? = nil
    /// The short job title its pill shows, e.g. "Tech".
    public var role: String? = nil
    /// One line on what it is responsible for.
    public var owns: String? = nil
    /// The title of its Keep page, when it works on one.
    public var taskTitle: String? = nil
    /// `keep:page/<id>` it works on.
    public var keepPage: String? = nil
    /// What it is for, in a line (the server's `goalOf`: the brief's Goal, else its outcome, page title or role).
    public var goal: String? = nil
    /// Its current session, the one its chat talks to; its session events end an optimistic busy.
    public var sessionId: String? = nil
    /// When each of its words to him past his read mark in its chat was written (ms), for the unread count.
    public var unreadAt: [Double]? = nil
    /// Its person in People: an `@` mention links there.
    public var personId: String? = nil
    /// Its threads (projects, a Keep page each); the `active` ones are offered by `@` in the composer.
    public var projects: [Project]? = nil

    /// One of its threads: a Keep page its rows are tagged with (`meta.projects`).
    public struct Project: Codable, Equatable {
        public var id: String
        public var title: String
        /// Listed: open (not closed by its agent, merged away, or its page Done).
        public var active: Bool

        public init(id: String, title: String, active: Bool = true) {
            self.id = id
            self.title = title
            self.active = active
        }

        /// A field that does not parse leaves the thread unlisted, never the agent unread.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
            title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
            active = ((try? c.decodeIfPresent(Bool.self, forKey: .active)) ?? false) && !id.isEmpty
        }
    }

    public struct SessionState: Codable, Equatable {
        public let state: String
    }

    public var id: String { slug }
    /// Busy by its own report, or sent a message a moment ago (`PaiExpected`).
    public var isBusy: Bool { isReportedBusy || PaiExpected.isExpected(slug) }
    /// Busy as the daemon reports it.
    public var isReportedBusy: Bool { status == "working" || status == "queued" || session?.state == "busy" }
    public var isPai: Bool { slug == PaiChat.rootSlug }
    public var isClosed: Bool { status == "closed" }
    public var briefLine: String { (brief ?? "").split(separator: "\n").first.map(String.init)?.paiPlain ?? "" }
    /// What it is for, in a line: what it owns, else the page it works on, else the brief's first line.
    public var job: String {
        if let owns, !owns.isEmpty { return owns }
        if let taskTitle, !taskTitle.isEmpty { return taskTitle }
        return briefLine
    }
}

/// One row of the message log (`GET /messages`): every word between the user, pai, its agents, routines and watchers.
public struct PaiLogMessage: Codable, Identifiable, Equatable {
    public struct Meta: Codable, Equatable {
        /// His message: the agents besides the one he wrote to that act on it and that only know of it (the 👀 chip).
        public struct Reached: Codable, Equatable {
            public var act: [String]
            public var know: [String]

            /// Who acts, then who only knows.
            public var all: [String] { act + know.filter { !act.contains($0) } }

            public init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                act = (try? c.decodeIfPresent([String].self, forKey: .act)) ?? []
                know = (try? c.decodeIfPresent([String].self, forKey: .know)) ?? []
            }
        }

        /// Where his message went (`protocol/route.ts`): a dev session it reached, or the agent that forwarded it there.
        public struct Route: Codable, Equatable {
            public var agent: String?
            public var session: String?
            public var title: String?
            public var by: String?
        }

        /// A draft card's row as the draft stood when it was last written; while pending, the live one is in `/drafts`.
        public struct DraftRow: Codable, Equatable {
            public var channel: String?
            public var fields: PaiDraft.Fields?
            public var status: String?
        }

        /// What his message answers (`meta.quote`): who wrote it, its first words and its row.
        public struct Quote: Codable, Equatable {
            public var from: String
            public var excerpt: String
            public var messageId: Int?
        }

        /// A file he attached, as the box keeps it.
        public struct File: Codable, Equatable {
            public var file: String
            public var name: String
        }

        public var event: String?
        public var askId: Int?
        public var options: [String]?
        public var priority: String?
        public var agent: String?
        /// An ask its agent took back: "Withdrawn: why".
        public var withdrawn: String?
        /// An ask he put off until this time (ms); it is out of `/needs` until then.
        public var snoozedUntil: Double?
        public var quote: Quote?
        public var optionDetails: [PaiOptionDetail?]?
        public var multiSelect: Bool?
        public var freeText: Bool?
        public var questions: [PaiCardQuestion]?
        /// A `call.ended` card: which call, how long, on which engine, what came of it.
        public var callId: String?
        public var durationS: Double?
        public var engine: String?
        public var headline: String?
        public var reached: Reached?
        /// His message: the filter chips he had on when he sent it, so it stays in that view whoever took it.
        public var showing: [String]?
        public var route: Route?
        /// A run's card (`PaiRun`), redrawn in place as its steps go.
        public var run: PaiRun?
        public var draftId: Int?
        public var draft: DraftRow?
        public var artifacts: [PaiArtifact]?
        /// Visual blocks (charts, tables, timelines); the app draws the box's pictures of them.
        public var blocks: [JSONValue]?
        /// Attachment names of the pictures the message came with.
        public var images: [String]?
        public var files: [File]?

        public init() {}

        /// Every field is optional and pai adds to them over time; one that does not parse is left out, not the row.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func field<T: Decodable>(_ key: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
            event = field(.event)
            askId = field(.askId)
            options = field(.options)
            priority = field(.priority)
            agent = field(.agent)
            withdrawn = field(.withdrawn)
            snoozedUntil = field(.snoozedUntil)
            quote = field(.quote)
            optionDetails = field(.optionDetails)
            multiSelect = field(.multiSelect)
            freeText = field(.freeText)
            questions = field(.questions)
            callId = field(.callId)
            durationS = field(.durationS)
            engine = field(.engine)
            headline = field(.headline)
            reached = field(.reached)
            showing = field(.showing)
            route = field(.route)
            run = field(.run)
            draftId = field(.draftId)
            draft = field(.draft)
            artifacts = field(.artifacts)
            blocks = field(.blocks)
            images = field(.images)
            files = field(.files)
        }
    }

    public let id: Int
    /// "user", "root", an agent's slug, "routine:<id>", "watcher:<source>".
    public let from: String
    public let to: String
    /// chat, report, request, ask, answer, notice, event.
    public let kind: String
    public let body: String
    public var meta: Meta
    public let createdAt: Double
    /// An event row's SF Symbol, drawn by the box from pai's one table (`EVENT_ICONS`); nil for any other row.
    public let icon: String?
    /// His row: where it was sent, drawn by the box (`protocol/route.ts` `destinationOf`): the agents that took it and
    /// the threads it went into; nil when it went to no one in particular.
    public var destination: Destination?

    /// Where his message was sent, as the box draws it: each agent's face and name and each thread's title as they are now.
    public struct Destination: Codable, Equatable {
        public struct Agent: Codable, Equatable {
            public var id: String
            public var name: String
            public var avatar: String?
        }

        public struct Thread: Codable, Equatable {
            public var id: String
            public var title: String
        }

        public var agents: [Agent]
        public var threads: [Thread]

        public init(agents: [Agent], threads: [Thread]) {
            self.agents = agents
            self.threads = threads
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            agents = (try? c.decodeIfPresent([Agent].self, forKey: .agents)) ?? []
            threads = (try? c.decodeIfPresent([Thread].self, forKey: .threads)) ?? []
        }

        /// Nothing to draw: sent to everyone.
        public var isEmpty: Bool { agents.isEmpty && threads.isEmpty }
    }

    public init(id: Int, from: String, to: String, kind: String, body: String, meta: Meta = Meta(), createdAt: Double, icon: String? = nil, destination: Destination? = nil) {
        self.id = id
        self.from = from
        self.to = to
        self.kind = kind
        self.body = body
        self.meta = meta
        self.createdAt = createdAt
        self.icon = icon
        self.destination = destination
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        from = try c.decode(String.self, forKey: .from)
        to = try c.decode(String.self, forKey: .to)
        kind = try c.decode(String.self, forKey: .kind)
        body = (try? c.decodeIfPresent(String.self, forKey: .body)) ?? ""
        meta = (try? c.decodeIfPresent(Meta.self, forKey: .meta)) ?? Meta()
        createdAt = (try? c.decodeIfPresent(Double.self, forKey: .createdAt)) ?? 0
        icon = try? c.decodeIfPresent(String.self, forKey: .icon)
        destination = (try? c.decodeIfPresent(Destination.self, forKey: .destination))?.flatMap { $0.isEmpty ? nil : $0 }
    }

    public var date: Date { Date(timeIntervalSince1970: createdAt / 1000) }

    /// Where the box draws each of the row's blocks as a picture.
    public var blockPictures: [String] {
        (meta.blocks ?? []).indices.map { "/messages/\(id)/blocks/\($0).png" }
    }
    public var firstLine: String { body.split(separator: "\n").first.map(String.init)?.paiPlain ?? "" }
}

extension String {
    public var paiNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

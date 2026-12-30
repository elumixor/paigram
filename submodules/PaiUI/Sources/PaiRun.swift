import Foundation

/// A run (pai's `protocol/run.ts`, `meta.run` on its chat row, `GET /runs/:id`): multi-step work he watches live, one
/// card redrawn in place on `message.updated`. Its steps are a log: a finished one never changes but for its buttons.
/// A step that needs him (`needs_you`) carries what it asks (`ask`); his answer is a press on one of its buttons
/// (`POST /runs/:id/press {step, button, text?}`), an approve step's through the card it names (`PaiApprove`). A step
/// may carry a screenshot (`image`) and a live view of the page it works on (`live`, Watch live). Fields
/// pai adds later are ignored; a state this app does not know reads as the nearest one it does, an ask kind it does not
/// know as no ask, so a newer kind never breaks this build.
public struct PaiRun: Codable, Equatable {
    public enum State: String, Codable {
        case running, waiting, done, failed, cancelled

        public init(from decoder: Decoder) throws {
            self = State(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .running
        }

        public var isEnded: Bool { self == .done || self == .failed || self == .cancelled }
    }

    public let id: Int
    /// The agent whose work it is.
    public let owner: String
    public let goal: String
    /// Long task instructions are available on disclosure, never used as the short goal.
    public let description: String?
    public let subtitle: String?
    /// A lucide icon name (`PaiRun.symbol`).
    public let icon: String?
    public let state: State
    public let steps: [Step]
    /// How it ended, in a line.
    public let result: String?
    public let createdAt: Double
    public let endedAt: Double?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        owner = try c.decode(String.self, forKey: .owner)
        goal = try c.decode(String.self, forKey: .goal)
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        subtitle = try? c.decodeIfPresent(String.self, forKey: .subtitle)
        icon = try? c.decodeIfPresent(String.self, forKey: .icon)
        state = try c.decode(State.self, forKey: .state)
        steps = try c.decode([Step].self, forKey: .steps)
        result = try? c.decodeIfPresent(String.self, forKey: .result)
        createdAt = (try? c.decodeIfPresent(Double.self, forKey: .createdAt)) ?? 0
        endedAt = try? c.decodeIfPresent(Double.self, forKey: .endedAt)
    }

    private enum CodingKeys: String, CodingKey { case id, owner, goal, description, subtitle, icon, state, steps, result, createdAt, endedAt }

    /// It waits on him now: a step of it does.
    public var waitsOnYou: Bool { !state.isEnded && steps.contains { $0.state == .needsYou } }

    /// Browser work occupies one line. Keep pending decisions usable without exposing the attempt log.
    public var compactBrowser: Bool { icon == "globe" }

    public func visibleSteps(expanded: Bool) -> [Step] {
        if expanded { return steps }
        if !compactBrowser { return state.isEnded && state != .failed ? [] : steps }
        return state.isEnded ? [] : steps.filter { $0.state == .needsYou }
    }

    /// Part of every cached row list's name: raised when a run cached by an older build would read differently (a
    /// browser step's approval became a browser task's grant), so no screen opens on rows the box no longer sends.
    static let cacheVersion = 4

    /// The `/needs` id of a run's step, the key his answer settles (`PaiSettled`).
    public static func needId(run: Int, step: String) -> String { "run:\(run):\(step)" }

    /// What a press sends (`POST /runs/:id/press`): the step, the button, and the code or words typed, if any.
    public static func pressBody(step: String, button: String, text: String?) -> [String: String] {
        var body = ["step": step, "button": button]
        if let text = text?.paiNonEmpty { body["text"] = text }
        return body
    }

    /// The SF Symbol for a run's or a button's lucide icon name (the set the web client draws).
    public static func symbol(_ icon: String?) -> String? {
        switch icon ?? "" {
        case "globe", "monitor": return "globe"
        case "package": return "shippingbox"
        case "smartphone": return "iphone"
        case "terminal": return "terminal"
        case "laptop": return "laptopcomputer"
        case "forward": return "arrowshape.turn.up.right"
        case "badge-check": return "checkmark.seal"
        case "circle-check": return "checkmark.circle"
        case "clock": return "clock"
        case "cloud-upload": return "icloud.and.arrow.up"
        case "download": return "arrow.down.circle"
        case "external-link": return "arrow.up.right.square"
        case "hammer": return "hammer"
        case "play": return "play"
        case "rotate-ccw": return "arrow.counterclockwise"
        case "x": return "xmark"
        default: return nil
        }
    }

    public struct Step: Codable, Equatable, Identifiable {
        public enum State: String, Codable {
            case pending, running, done, failed, skipped
            case needsYou = "needs_you"

            public init(from decoder: Decoder) throws {
                self = State(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .pending
            }

            /// Ended: nothing about it changes again but its buttons.
            public var isFinished: Bool { self == .done || self == .failed || self == .skipped }
        }

        public let id: String
        public let title: String
        public let state: State
        /// The line under it: what happens now, or how it ended.
        public let message: String?
        public let paymentWarning: String?

        /// Older releases included the warning only in the failure message.
        public var retryWarning: String? {
            if let warning = paymentWarning?.paiNonEmpty { return warning }
            guard let message, message.localizedCaseInsensitiveContains("may have gone through") else { return nil }
            return message
        }

        public func disclosedImage(_ open: Bool) -> String? { open ? image : nil }
        /// Its fine detail, folded.
        public let detail: [String]
        public let url: String?
        /// How far its work is, 0...1.
        public let progress: Double?
        /// What it asks of him; nil for a kind this app does not know.
        public let ask: Ask?
        public let answer: Answer?
        public let buttons: [Button]
        /// A screenshot of the page it works or pauses on, a path on pai (`/browser-tasks/<id>/<name>.png`).
        public let image: String?
        /// A live view of that page, a path on pai (`/m/browser/ui/?tab=<id>`): Watch live while it is unfinished.
        public let live: String?
        public let startedAt: Double?
        public let endedAt: Double?

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            title = try c.decode(String.self, forKey: .title)
            state = try c.decode(State.self, forKey: .state)
            message = try? c.decodeIfPresent(String.self, forKey: .message)
            paymentWarning = try? c.decodeIfPresent(String.self, forKey: .paymentWarning)
            detail = (try? c.decodeIfPresent([String].self, forKey: .detail)) ?? []
            url = try? c.decodeIfPresent(String.self, forKey: .url)
            progress = try? c.decodeIfPresent(Double.self, forKey: .progress)
            ask = try? c.decodeIfPresent(Ask.self, forKey: .ask)
            answer = try? c.decodeIfPresent(Answer.self, forKey: .answer)
            buttons = (try? c.decodeIfPresent([Button].self, forKey: .buttons)) ?? []
            image = try? c.decodeIfPresent(String.self, forKey: .image)
            live = try? c.decodeIfPresent(String.self, forKey: .live)
            startedAt = try? c.decodeIfPresent(Double.self, forKey: .startedAt)
            endedAt = try? c.decodeIfPresent(Double.self, forKey: .endedAt)
        }

        private enum CodingKeys: String, CodingKey { case id, title, state, message, paymentWarning, detail, url, progress, ask, answer, buttons, image, live, startedAt, endedAt }

        /// What it asks while it waits on him.
        public var waiting: Ask? { state == .needsYou ? ask : nil }

        /// The button a typed answer goes with: the primary one, else the first that is no link.
        public var submit: Button? {
            buttons.first { $0.url == nil && $0.primary } ?? buttons.first { $0.url == nil }
        }
    }

    /// What a `needs_you` step asks of him.
    public enum Ask: Codable, Equatable {
        /// Approve the card `hash` on this iPhone (`PaiApprove`).
        case approve(hash: String, change: PaiChange)
        /// A one-time code a site sent him (`sentTo`: where), sent once `length` characters are in.
        case code(sentTo: String?, length: Int?, expiresAt: Double?, wrong: Bool)
        /// Approve in another app on his phone (`digits`: the number to tap); nothing to press here.
        case confirmOnPhone(digits: String?, expiresAt: Double)
        case choice(question: String)
        /// A text, starting as `value` (his task to edit); a secret one (a password) is taken only from pai's own page.
        case input(question: String, secret: Bool, value: String?)
        case instruction(text: String)
        /// Take over the box's browser at `url`, then a button.
        case liveView(url: String, text: String)

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func text(_ key: CodingKeys) throws -> String { try c.decode(String.self, forKey: key) }
            let kind = try text(.kind)
            switch kind {
            case "approve": self = .approve(hash: try text(.hash), change: try c.decode(PaiChange.self, forKey: .change))
            case "code":
                self = .code(sentTo: try? c.decodeIfPresent(String.self, forKey: .sentTo), length: try? c.decodeIfPresent(Int.self, forKey: .length),
                             expiresAt: try? c.decodeIfPresent(Double.self, forKey: .expiresAt), wrong: (try? c.decodeIfPresent(Bool.self, forKey: .wrong)) ?? false)
            case "confirm_on_phone": self = .confirmOnPhone(digits: try? c.decodeIfPresent(String.self, forKey: .digits), expiresAt: try c.decode(Double.self, forKey: .expiresAt))
            case "choice": self = .choice(question: try text(.question))
            case "input":
                self = .input(question: try text(.question), secret: (try? c.decodeIfPresent(Bool.self, forKey: .secret)) ?? false,
                              value: try? c.decodeIfPresent(String.self, forKey: .value))
            case "instruction": self = .instruction(text: try text(.text))
            case "live_view": self = .liveView(url: try text(.url), text: try text(.text))
            default: throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown ask kind \(kind)")
            }
        }

        /// The question a choice or a short text puts to him.
        public var question: String? {
            switch self {
            case let .choice(question), let .input(question, _, _): return question
            default: return nil
            }
        }

        /// Written back as pai sent it, for the chat's cache.
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case let .approve(hash, change):
                try c.encode("approve", forKey: .kind)
                try c.encode(hash, forKey: .hash)
                try c.encode(change, forKey: .change)
            case let .code(sentTo, length, expiresAt, wrong):
                try c.encode("code", forKey: .kind)
                try c.encodeIfPresent(sentTo, forKey: .sentTo)
                try c.encodeIfPresent(length, forKey: .length)
                try c.encodeIfPresent(expiresAt, forKey: .expiresAt)
                try c.encode(wrong, forKey: .wrong)
            case let .confirmOnPhone(digits, expiresAt):
                try c.encode("confirm_on_phone", forKey: .kind)
                try c.encodeIfPresent(digits, forKey: .digits)
                try c.encode(expiresAt, forKey: .expiresAt)
            case let .choice(question):
                try c.encode("choice", forKey: .kind)
                try c.encode(question, forKey: .question)
            case let .input(question, secret, value):
                try c.encode("input", forKey: .kind)
                try c.encode(question, forKey: .question)
                try c.encode(secret, forKey: .secret)
                try c.encodeIfPresent(value, forKey: .value)
            case let .instruction(text):
                try c.encode("instruction", forKey: .kind)
                try c.encode(text, forKey: .text)
            case let .liveView(url, text):
                try c.encode("live_view", forKey: .kind)
                try c.encode(url, forKey: .url)
                try c.encode(text, forKey: .text)
            }
        }

        private enum CodingKeys: String, CodingKey { case kind, hash, change, sentTo, length, expiresAt, wrong, digits, question, secret, value, text, url }
    }

    /// How a step's question was settled: his press, or his own earlier words in the chat.
    public struct Answer: Codable, Equatable {
        public let text: String
        public let by: String

        public var fromChat: Bool { by == "chat" }
    }

    public struct Button: Codable, Equatable, Identifiable {
        public let id: String
        public let label: String
        /// Opens this link instead of pressing.
        public let url: String?
        public let primary: Bool
        public let icon: String?

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
            url = try? c.decodeIfPresent(String.self, forKey: .url)
            primary = (try? c.decodeIfPresent(Bool.self, forKey: .primary)) ?? false
            icon = try? c.decodeIfPresent(String.self, forKey: .icon)
        }

        private enum CodingKeys: String, CodingKey { case id, label, url, primary, icon }
    }
}

import Foundation

/// A connector's card (`meta.card.view`, `@desk/connector`'s `CardView`): the dev connector's build card and its kin.
/// `state` is the host's closure once every row is closed (superseded by a newer card, or invalidated by him): the
/// card is then drawn folded, with no buttons.
public struct PaiCardView: Codable, Equatable {
    public struct Button: Codable, Equatable {
        public let id: String
        public let label: String
        public let icon: String?
        public let primary: Bool
        public let url: String?

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
            icon = try? c.decodeIfPresent(String.self, forKey: .icon)
            primary = (try? c.decodeIfPresent(Bool.self, forKey: .primary)) ?? false
            url = try? c.decodeIfPresent(String.self, forKey: .url)
        }

        private enum CodingKeys: String, CodingKey { case id, label, icon, primary, url }
    }

    public struct Row: Codable, Equatable {
        public let id: String
        public let title: String
        public let state: String?
        public let message: String?
        public let url: String?
        public let supersededBy: String?
        public let buttons: [Button]
        /// How far its work is, 0...1, drawn as a bar (an estimate).
        public let progress: Double?

        public init(id: String, title: String, state: String?, message: String?, url: String?, supersededBy: String?, buttons: [Button], progress: Double? = nil) {
            self.id = id
            self.title = title
            self.state = state
            self.message = message
            self.url = url
            self.supersededBy = supersededBy
            self.buttons = buttons
            self.progress = progress
        }

        /// Just pressed: running, "Starting…", no buttons, until the connector redraws it (`PaiPressed`).
        public var running: Row {
            Row(id: id, title: title, state: "running", message: "Starting…", url: url, supersededBy: supersededBy, buttons: [], progress: progress)
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
            state = try? c.decodeIfPresent(String.self, forKey: .state)
            message = try? c.decodeIfPresent(String.self, forKey: .message)
            url = try? c.decodeIfPresent(String.self, forKey: .url)
            supersededBy = PaiCardView.idString(c, .supersededBy)
            buttons = (try? c.decodeIfPresent([Button].self, forKey: .buttons)) ?? []
            progress = try? c.decodeIfPresent(Double.self, forKey: .progress)
        }

        /// Closed by the host: it lost its buttons and reads as its closure.
        public var isClosed: Bool { state == "superseded" || state == "invalidated" }

        private enum CodingKeys: String, CodingKey { case id, title, state, message, url, supersededBy, buttons, progress }
    }

    public let title: String
    public let subtitle: String?
    public let icon: String?
    public let rows: [Row]
    public let buttons: [Button]
    public let state: String?
    public let supersededBy: String?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        subtitle = try? c.decodeIfPresent(String.self, forKey: .subtitle)
        icon = try? c.decodeIfPresent(String.self, forKey: .icon)
        rows = (try? c.decodeIfPresent([Row].self, forKey: .rows)) ?? []
        buttons = (try? c.decodeIfPresent([Button].self, forKey: .buttons)) ?? []
        state = try? c.decodeIfPresent(String.self, forKey: .state)
        supersededBy = PaiCardView.idString(c, .supersededBy)
    }

    /// A card the host closed: folded to its head and the closure, every button gone (Install, Retry, Cancel…),
    /// whatever the connector's own view still lists.
    public var isClosed: Bool { state == "superseded" || state == "invalidated" }

    /// What a closed card or row says: "Superseded by #12", "Invalidated".
    public static func closure(_ state: String?, by: String?) -> String? {
        switch state {
        case "superseded": return by.map { "Superseded by #\($0)" } ?? "Superseded"
        case "invalidated": return "Invalidated"
        default: return nil
        }
    }

    /// What a row's state reads as beside its title.
    public static func label(_ state: String?) -> String? {
        switch state {
        case "pending": return "Pending"
        case "running": return "Running"
        case "succeeded": return "Done"
        case "failed": return "Failed"
        case "interrupted": return "Interrupted"
        case "cancelled": return "Cancelled"
        default: return nil
        }
    }

    /// The SF Symbol for a connector's icon name (lucide's kebab-case, the set the web client draws).
    public static func symbol(_ icon: String?) -> String? {
        switch icon ?? "" {
        case "badge-check": return "checkmark.seal"
        case "circle-check": return "checkmark.circle"
        case "clock": return "clock"
        case "cloud-upload": return "icloud.and.arrow.up"
        case "download": return "arrow.down.circle"
        case "external-link": return "arrow.up.right.square"
        case "hammer": return "hammer"
        case "hourglass": return "hourglass"
        case "laptop": return "laptopcomputer"
        case "loader": return "arrow.triangle.2.circlepath"
        case "package": return "shippingbox"
        case "play": return "play"
        case "rotate-ccw": return "arrow.counterclockwise"
        case "smartphone": return "iphone"
        case "terminal": return "terminal"
        case "x": return "xmark"
        default: return nil
        }
    }

    /// `supersededBy` is a row id, written as a string or a number.
    private static func idString<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> String? {
        if let s = try? c.decodeIfPresent(String.self, forKey: key) { return s.paiNonEmpty }
        if let n = try? c.decodeIfPresent(Int.self, forKey: key) { return String(n) }
        return nil
    }

    private enum CodingKeys: String, CodingKey { case title, subtitle, icon, rows, buttons, state, supersededBy }
}

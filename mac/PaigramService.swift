import AppKit
import AuthenticationServices
import Combine
import Foundation
import Security
import UniformTypeIdentifiers
import WebKit

enum PGSpace: Int, CaseIterable, Identifiable, Codable {
    case all, telegram, agents, requests, email, whatsapp, viber, linkedin, datovka, muted, spam, archive
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .all: return "All Chats"
        case .archive: return "Archived Chats"
        case .requests: return "Requests"
        case .agents: return "Agents"
        case .muted: return "Muted"
        case .spam: return "Spam"
        default: return PGService.channelTitle(channel)
        }
    }

    // Swift can omit enum names in release builds. Keep wire names independent
    // of enum descriptions and the integer IDs persisted in folder preferences.
    var channel: String {
        switch self {
        case .all: return "all"
        case .telegram: return "telegram"
        case .agents: return "agents"
        case .requests: return "requests"
        case .email: return "email"
        case .whatsapp: return "whatsapp"
        case .viber: return "viber"
        case .linkedin: return "linkedin"
        case .datovka: return "datovka"
        case .muted: return "muted"
        case .spam: return "spam"
        case .archive: return "archived"
        }
    }

    var accountsURL: URL {
        URL(string: "https://messages.desk.atmagaming.com/?accounts=" + channel)!
    }

    static let channels: [Self] = [.email, .whatsapp, .viber, .linkedin, .datovka]
    static let sources: [Self] = [.telegram, .agents, .requests] + channels
    static let tabs: [Self] = sources + [.muted, .spam]
    static let folders: [Self] = [.all] + tabs
}

struct PGFolderChoice: Equatable {
    enum ID: Hashable {
        case source(PGSpace)
        case personal(Int32)
    }

    let id: ID
    let title: String

    private var names: [String] {
        switch id {
        case .source(.email): return [title, "emails", "mail"]
        case .source(.telegram): return [title, "tg"]
        case .source(.whatsapp): return [title, "wa"]
        case .source(let space): return [title, space.title]
        case .personal: return [title]
        }
    }

    static func matches(_ query: String, in choices: [Self]) -> [Self] {
        func key(_ string: String) -> String {
            string.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .filter { !$0.isWhitespace && $0 != "-" }
        }
        let text = key(query)
        guard !text.isEmpty else { return [] }
        var exact = [Self]()
        var partial = [Self]()
        for choice in choices {
            let names = choice.names.map(key)
            if names.contains(text) {
                exact.append(choice)
            } else if names.contains(where: { $0.hasPrefix(text) }) {
                partial.append(choice)
            }
        }
        return exact + partial
    }
}

enum PGFlag: String, Codable { case muted, archived, spam, pinned, unread }

struct PGThreadState: Codable, Equatable {
    var muted = false
    var archived = false
    var spam = false
    var pinned = false
}

struct PGOverride: Codable, Equatable {
    var muted, archived, spam, pinned: Bool?
    var readThrough: Double?
    var clearedUnread: Int?
    var unread: Bool?
}

struct PGPreferences: Codable, Equatable {
    var excluded = Set<PGSpace>()
    var flags = [String: PGOverride]()
    var hideMuted = false
    var unreadOnly = false
    // Optional so existing saved preferences decode without a migration.
    var unreadSources: Set<PGSpace>?

    func filtersUnread(_ space: PGSpace) -> Bool {
        space == .all ? unreadOnly : unreadSources?.contains(space) == true
    }

    mutating func toggleUnread(_ space: PGSpace) {
        if space == .all { unreadOnly.toggle(); return }
        var sources = unreadSources ?? []
        if !sources.insert(space).inserted { sources.remove(space) }
        unreadSources = sources
    }

    mutating func toggleSource(_ source: PGSpace) {
        if !excluded.insert(source).inserted { excluded.remove(source) }
    }

    mutating func toggle(_ flag: PGFlag, row: PGConversation) {
        var value = flags[row.id] ?? PGOverride()
        switch flag {
        case .archived: value.archived = !row.state.archived
        case .spam: value.spam = !row.state.spam
        case .muted: value.muted = !row.state.muted
        case .pinned: value.pinned = !row.state.pinned
        case .unread:
            value.unread = row.unread == 0
            value.readThrough = row.last
            if case .thread(let thread) = row.destination { value.clearedUnread = thread.unread }
        }
        flags[row.id] = value
    }
}

struct PGConversation: Equatable, Identifiable {
    let source: PGSpace
    let destination: PGDestination
    let preview: String
    var last: Double = 0
    var unread = 0
    var state = PGThreadState()
    var retry = false
    var id: String { retry ? "retry:" + source.channel : destination.id }
    var canOrganize: Bool {
        if case .connection = destination { return false }
        return destination.id != "controls" && destination.id != "agent:*"
    }
    var timestamp: Int32 { Int32(clamping: Int64(last / 1000)) }

    var actions: [(PGFlag, String)] {
        [(.unread, unread > 0 ? "Mark as Read" : "Mark as Unread"),
         (.pinned, state.pinned ? "Unpin" : "Pin"),
         (.muted, state.muted ? "Unmute" : "Mute"),
         (.archived, state.archived ? "Unarchive" : "Archive"),
         (.spam, state.spam ? "Not Spam" : "Move to Spam")]
    }

    func applying(_ prefs: PGPreferences) -> Self {
        guard let flag = prefs.flags[id] else { return self }
        var copy = self
        copy.state.archived = flag.archived ?? state.archived
        copy.state.spam = flag.spam ?? state.spam
        copy.state.muted = flag.muted ?? state.muted
        copy.state.pinned = flag.pinned ?? state.pinned
        if let through = flag.readThrough {
            if last <= through {
                copy.unread = flag.unread == true ? max(1, unread) : 0
            } else if unread > 0, let cleared = flag.clearedUnread {
                // A provider can still include locally read messages in its total.
                copy.unread = max(1, unread - cleared)
            }
        }
        return copy
    }
}

struct PGFolderData: Equatable {
    var rows = [PGConversation]()
    var preferences = PGPreferences()
    var signedIn = false
    var loading = Set<PGSpace>()
    var failures = Set<PGSpace>()
    var connections = [PGSpace: PGInbox.Channel]()

    func connectionRow(_ space: PGSpace) -> PGConversation? {
        guard signedIn, !failures.contains(space), let status = connections[space] else { return nil }
        let preview: String
        switch status.state {
        case "needs_login" where space == .viber: preview = "Link your phone with a QR code"
        case "needs_login": preview = "Sign in to load conversations"
        case "error" where space != .datovka: preview = "Sync failed · Check connection"
        case "connecting" where space != .datovka: preview = "Connecting…"
        case "off" where space != .datovka: preview = "Not connected · Open account settings"
        default:
            if space == .datovka, let boxes = status.boxes, !boxes.isEmpty {
                func label(_ id: String) -> String {
                    switch boxes.first(where: { $0.id == id })?.state {
                    case "connected": return "connected"
                    case "connecting": return "checking"
                    case "off": return "paused"
                    default: return "check login"
                    }
                }
                preview = "Personal " + label("fo") + " · Business " + label("osvc")
            } else { return nil }
        }
        return PGConversation(source: space, destination: .connection(space), preview: preview)
    }

    func visible(_ folder: PGSpace, query: String = "") -> [PGConversation] {
        rows.filter { row in
            if preferences.filtersUnread(folder) && row.unread == 0 { return false }
            if !query.isEmpty && !(row.destination.title + " " + row.preview).localizedCaseInsensitiveContains(query) { return false }
            if folder == .spam { return row.state.spam }
            if row.state.spam { return false }
            if folder == .archive { return row.state.archived }
            if row.state.archived { return false }
            if folder == .muted { return row.state.muted }
            if folder == .all {
                return !preferences.excluded.contains(row.source) && !(preferences.hideMuted && row.state.muted)
                    && row.canOrganize
            }
            return row.source == folder
        }
    }

    /// Count each inbox thread once, independently of the visible tab and All Chats filters.
    /// Native Telegram supplies its own total when connected.
    func unreadTotal(includeMuted: Bool = false, chats: Bool = false) -> Int32 {
        guard signedIn else { return 0 }
        var total: Int64 = 0
        for row in rows where row.canOrganize && !row.retry && row.unread > 0 {
            if row.state.spam || row.state.archived || (row.state.muted && !includeMuted) { continue }
            total += chats ? 1 : Int64(Int32(clamping: row.unread))
        }
        return Int32(clamping: total)
    }

    func count(_ folder: PGSpace) -> Int {
        visible(folder).filter { $0.unread > 0 && (!$0.state.muted || folder == .muted) }.count
    }
}

struct PGInbox: Decodable {
    struct Channel: Decodable, Equatable {
        struct Box: Decodable, Equatable { let id, state: String }
        let name, title: String
        let state: String?
        let boxes: [Box]?
    }
    struct Avatar: Decodable, Equatable { let channel, account, peer: String }
    struct Thread: Decodable, Identifiable, Equatable {
        let key, title, preview, channel: String
        let unread: Int
        let last: Double
        let avatar: Avatar?
        let state: PGThreadState?
        let correspondent: String?

        var canReply: Bool { ["email", "telegram", "whatsapp", "linkedin", "viber"].contains(channel) }

        var canAttach: Bool { ["email", "telegram", "whatsapp"].contains(channel) }

        // Match Messages' threadPath. Always pin the message, even on a multi-channel person thread.
        func sendRequest(reply: PGHistory.Message?, source: PGHistory.Message?, text: String,
                         attachment: URL?, session: String) throws -> URLRequest {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let operation = reply == nil ? "/send" : "/reply"
            guard canReply, let route = reply ?? source, route.channel == channel, !route.id.isEmpty, !text.isEmpty,
                  !key.isEmpty, key != ".", key != "..", !session.isEmpty,
                  let path = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))),
                  let url = URL(string: "https://messages.desk.atmagaming.com/api/threads/" + path + operation)
            else { throw PGFailure("Reopen the conversation to choose a destination.") }
            guard text.utf16.count <= 20_000 else { throw PGFailure("Shorten your message to 20,000 characters.") }
            var body: [String: Any] = ["text": text]
            if let reply {
                body["via"] = reply.id
            } else {
                body["channel"] = channel
                body["source"] = route.id
            }
            if let attachment {
                guard canAttach, attachment.isFileURL,
                      let values = try? attachment.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .contentTypeKey]),
                      values.isRegularFile == true, let size = values.fileSize, size > 0 else {
                    throw PGFailure("Choose a nonempty file you can open.")
                }
                let limit = channel == "email" ? 25 : 64
                guard size <= limit * 1024 * 1024 else { throw PGFailure("Choose a file up to \(limit) MB.") }
                guard let data = try? Data(contentsOf: attachment), data.count == size else { throw PGFailure("Could not read the file.") }
                body["files"] = [["name": attachment.lastPathComponent, "mime": values.contentType?.preferredMIMEType ?? "application/octet-stream",
                                  "b64": data.base64EncodedString()]]
            }
            var request = URLRequest(url: url, timeoutInterval: 270)
            request.httpMethod = "POST"
            request.setValue("Bearer " + session, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            return request
        }

        var displayTitle: String {
            guard channel == "email" else { return title }
            if let name = correspondent?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
            if key.hasPrefix("email:"), key.contains("@") { return String(key.dropFirst(6)) }
            return title
        }
        var id: String { channel + ":" + key }
    }
    let channels: [Channel]
    let threads: [Thread]
}

struct PGOriginalEmail: Decodable {
    let html, text: String?

    var hasRemoteImages: Bool {
        let sources = #"(?i)(?:\b(?:src|srcset|background)\s*=|\burl\()\s*["']?\s*https://"#
        return html?.range(of: sources, options: .regularExpression) != nil
    }
}

struct PGHistory: Decodable {
    struct Part: Decodable { let kind: String; let url, name, text: String? }
    struct Digest: Decodable {
        struct Action: Decodable { let label, url: String }
        let summary: String?
        let actions: [Action]?
    }
    struct Message: Decodable, Identifiable {
        let id, direction, text: String
        let fromName, subject, channel, summary, excerpt: String?
        let digest: Digest?
        let parts: [Part]?
        let at: Double
    }
    let messages: [Message]
}

struct PGAgent: Decodable, Identifiable, Equatable {
    let slug, name, kind: String
    let role, status, brief, avatar: String?
    let lastActive: Double?
    var id: String { slug }
}
struct PGLog: Decodable {
    let id: Int
    let from: String
    let body: String?
    let createdAt: Double
}
struct PGNeed: Decodable, Identifiable, Equatable {
    let id, from, question, kind: String
    let options: [String]
    let createdAt: Double
    let freeText: Bool?
    let agent: String?

    func owner(in agents: [PGAgent]) -> PGAgent? {
        if let agent, !agent.isEmpty { return agents.first { $0.slug == agent } }
        let matches = agents.filter { $0.name == from }
        return matches.count == 1 ? matches.first : nil
    }
}
struct PGHealth: Decodable { let version: String; let uptime: Double }
struct PGPause: Decodable { struct Soft: Decodable { let paused: Bool }; let soft: Soft }
struct PGSessions: Decodable {
    struct Item: Identifiable, Decodable {
        let sessionId: String
        let title, state, agent, project: String?
        var id: String { sessionId }
    }
    let live: [Item]
}
struct PGRoutine: Decodable, Identifiable {
    let id: Int
    let name: String
    let schedule, agent: String?
    let enabled: Bool
}

enum PGDestination: Identifiable, Equatable {
    case connection(PGSpace)
    case thread(PGInbox.Thread), agent(PGAgent?), request(PGNeed, avatar: String?), controls
    var agentAvatar: String? {
        switch self {
        case .agent(let agent): return agent?.avatar
        case .request(_, let avatar): return avatar
        default: return nil
        }
    }
    var id: String {
        switch self {
        case .thread(let t): return t.id
        case .agent(let a): return "agent:" + (a?.slug ?? "*")
        case .request(let n, _): return "need:" + n.id
        case .connection(let space): return "connection:" + space.channel
        case .controls: return "controls"
        }
    }
    var title: String {
        switch self {
        case .thread(let t): return t.displayTitle
        case .agent(let a): return a?.name ?? "All agents"
        case .request(let n, _): return n.from
        case .connection(let space): return space.title + " Accounts"
        case .controls: return "Pai controls"
        }
    }
    var subtitle: String {
        switch self {
        case .thread(let t): return PGService.channelTitle(t.channel)
        case .agent(let a): return a?.role ?? "Pai"
        case .request: return "Request"
        case .connection: return "Accounts"
        case .controls: return "System"
        }
    }
}

struct PGFailure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

private final class PGNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Desk sign-in runs in its own WebKit view. Each linked account has an isolated, memory-only Clerk session.
@MainActor final class PGReplySession {
    let web: WKWebView

    init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: config)
        #if !PAIGRAM_DEV
        load()
        #endif
    }

    func load() {
        web.load(URLRequest(url: URL(string: "https://pai.desk.atmagaming.com/link")!))
    }

    func token() async -> String? {
        guard !web.isLoading, web.url?.host == "pai.desk.atmagaming.com", web.url?.path == "/link" else { return nil }
        // Desk's startClerk publishes the session on the page. Ask for a fresh short-lived API token per send.
        let result = try? await web.callAsyncJavaScript("""
            if (location.origin !== "https://pai.desk.atmagaming.com" || location.pathname !== "/link") return null;
            return await window.Clerk?.session?.getToken() ?? null;
            """, arguments: [:], in: nil, contentWorld: .page)
        guard let value = result as? String, !value.isEmpty else { return nil }
        return value
    }
}

enum PGReplyResult { case signIn, verified, unverified }

/// One session per Telegram account. Never send a device credential to a URL supplied by a message.
final class PGService: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    private static let origin = "https://pai.desk.atmagaming.com"
    private static let transport = URLSession(configuration: .ephemeral, delegate: PGNoRedirect(), delegateQueue: nil)
    private let account: String
    var standalone: Bool { account == "standalone" }
    @Published var space: PGSpace
    @Published var preferences = PGPreferences()
    @Published var loading = Set<PGSpace>()
    @Published var failures = Set<PGSpace>()
    private var preferencesKey: String { "Paigram.folders." + account }
    // Only the explicit "Connect native Telegram" path can hand off this sign-in.
    // No persistent account mapping, no reuse when adding a second Telegram account.
    private static var pendingTransfer = false
    func prepareTransfer() { Self.pendingTransfer = standalone && signedIn }
    static func cancelTransfer() { pendingTransfer = false }

    private weak var window: NSWindow?
    private var login: ASWebAuthenticationSession?
    private var credential: String?
    @Published private(set) var generation = UUID()
    private var localKey: String { "Paigram.useLinkedMac." + account }
    private var keychain: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.elumixor.paigram.mac.pai",
         kSecAttrAccount as String: account]
    }
    private let portraits = NSCache<NSString, NSImage>()
    @Published private(set) var signedIn = false
    @Published var loginError: String?
    @Published var selection: String?
    @Published var agents = [PGAgent]()
    @Published var needs = [PGNeed]()
    @Published private var boxes = [PGSpace: [String: PGInbox]]()
    @Published var inboxes = [String: PGInbox]()
    @Published var answers = [String: String]()
    var drafts = [String: String]()
    var attachments = [String: URL]()
    var replyTargets = [String: PGHistory.Message]()
    var replySession: PGReplySession?
    @Published private(set) var replying = Set<String>()
    @Published var replyNotice = [String: String]()
    var history = [String: [PGHistory.Message]]()
    var logs = [String: [PGLog]]()
    var onDisconnect: (() -> Void)?

    #if PAIGRAM_DEV
    var fixture: ((String, [String: String]) throws -> Data)?
    var fixtureReply: ((URLRequest) async throws -> (Data, Int))?
    init(preview: Bool, live: Bool = false) {
        account = "standalone"
        space = .all
        super.init()
        credential = live ? localDevice() : (preview ? "fixture" : nil)
        signedIn = credential != nil
    }
    #endif

    init(account: String, window: NSWindow) {
        self.account = account
        space = .all
        self.window = window
        super.init()
        portraits.countLimit = 200
        if let data = UserDefaults.standard.data(forKey: preferencesKey),
           let saved = try? JSONDecoder().decode(PGPreferences.self, from: data) { preferences = saved }
        if UserDefaults.standard.bool(forKey: localKey) {
            credential = localDevice()
        } else {
            var query = keychain
            query[kSecReturnData as String] = true
            var value: AnyObject?
            if SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess, let bytes = value as? Data {
                credential = String(data: bytes, encoding: .utf8)
            }
        }
        if !standalone && Self.pendingTransfer {
            Self.pendingTransfer = false
            if credential == nil {
                let source = PGService(account: "standalone", window: window)
                if let token = source.credential {
                    if UserDefaults.standard.bool(forKey: source.localKey) {
                        UserDefaults.standard.set(true, forKey: localKey)
                        UserDefaults.standard.removeObject(forKey: source.localKey)
                        credential = token
                    } else if SecItemUpdate(source.keychain as CFDictionary, [kSecAttrAccount as String: account] as CFDictionary) == errSecSuccess {
                        credential = token
                    }
                }
            }
        }
        signedIn = credential != nil
    }

    static func channelTitle(_ channel: String) -> String {
        ["whatsapp":"WhatsApp", "email":"Email", "viber":"Viber", "linkedin":"LinkedIn", "datovka":"Datovka"][channel] ?? channel.capitalized
    }

    // Only by explicit selection on a Mac with an existing user-linked Pai development session.
    // The program token in box.json cannot identify a person and is never used.
    private func localDevice() -> String? {
        struct Device: Decodable { let token: String }
        let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/pai/web-dev.json")
        guard let data = try? Data(contentsOf: path), let device = try? JSONDecoder().decode(Device.self, from: data),
              device.token.hasPrefix("pd_") else { return nil }
        return device.token
    }

    var hasLinkedMac: Bool { localDevice() != nil }
    func useLinkedMac() {
        guard let device = localDevice() else { return }
        UserDefaults.standard.set(true, forKey: localKey)
        credential = device
        loginError = nil
        signedIn = true
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window ?? ASPresentationAnchor() }

    func connect() {
        guard login == nil else { return }
        loginError = nil
        let nonce = UUID().uuidString
        let url = URL(string: Self.origin + "/link?state=" + nonce + "&name=Paigram%20Mac")!
        login = ASWebAuthenticationSession(url: url, callbackURLScheme: "paigram") { [weak self] callback, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.login = nil
                guard error == nil, let callback else { return }
                let params = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
                guard callback.scheme == "paigram", callback.host == "pai-auth",
                      params.first(where: { $0.name == "state" })?.value == nonce,
                      let token = params.first(where: { $0.name == "token" })?.value, token.hasPrefix("pd_") else {
                    self.loginError = "Pai could not link this Mac."
                    return
                }
                var item = self.keychain
                item[kSecValueData as String] = Data(token.utf8)
                item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                SecItemDelete(self.keychain as CFDictionary)
                guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
                    self.loginError = "Keychain could not save the sign-in."
                    return
                }
                UserDefaults.standard.removeObject(forKey: self.localKey)
                self.credential = token
                self.signedIn = true
            }
        }
        login?.presentationContextProvider = self
        if login?.start() != true {
            login = nil
            loginError = "Could not start sign-in."
        }
    }

    func disconnect(revoke: Bool = true) {
        if revoke && !UserDefaults.standard.bool(forKey: localKey), let token = credential {
            var req = URLRequest(url: URL(string: Self.origin + "/auth/devices/self")!)
            req.httpMethod = "DELETE"
            req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            Self.transport.dataTask(with: req).resume()
        }
        UserDefaults.standard.removeObject(forKey: localKey)
        SecItemDelete(keychain as CFDictionary)
        Self.cancelTransfer()
        generation = UUID()
        credential = nil
        signedIn = false
        selection = nil
        agents = []
        needs = []
        answers = [:]
        drafts = [:]
        attachments = [:]
        replyTargets = [:]
        replySession = nil
        replying = []
        replyNotice = [:]
        inboxes = [:]
        boxes = [:]
        history = [:]
        logs = [:]
        portraits.removeAllObjects()
        failures = []
        loading = []
        space = .all
        preferences = PGPreferences()
        UserDefaults.standard.removeObject(forKey: preferencesKey)
        onDisconnect?()
    }

    @MainActor private func fetch(_ path: String, query: [String:String] = [:], body: [String:Any]? = nil) async throws -> Data {
        guard let credential, var url = URLComponents(string: Self.origin), path.hasPrefix("/") else { throw CancellationError() }
        #if PAIGRAM_DEV
        guard body == nil else { throw PGFailure("Development checks are read-only.") }
        if let fixture { return try fixture(path, query) }
        guard credential != "fixture" else { throw CancellationError() }
        #endif
        let start = generation
        url.path = path
        if !query.isEmpty {
            url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let target = url.url else { throw PGFailure("Invalid request.") }
        var request = URLRequest(url: target, timeoutInterval: body == nil ? 25 : 120)
        request.setValue("Bearer " + credential, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await Self.transport.data(for: request)
        try Task.checkCancellation()
        guard start == generation else { throw CancellationError() }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 {
            #if !PAIGRAM_DEV
            disconnect(revoke: false)
            #endif
            throw PGFailure("Sign in again.")
        }
        guard (200..<300).contains(code) else { throw PGFailure("Pai could not complete the request (HTTP " + String(code) + ").") }
        return data
    }

    @MainActor func send(_ thread: PGInbox.Thread, reply: PGHistory.Message?, source: PGHistory.Message? = nil,
                         attachment: URL? = nil, input: String) async throws -> PGReplyResult {
        let id = thread.id
        guard signedIn, replying.insert(id).inserted else { throw CancellationError() }
        let start = generation
        defer { if start == generation { replying.remove(id) } }
        #if PAIGRAM_DEV
        guard let fixtureReply, credential == "fixture" else { throw PGFailure("Development checks are read-only.") }
        let session = "fixture-person"
        #else
        guard let session = await replySession?.token() else { return .signIn }
        #endif
        guard generation == start else { throw CancellationError() }
        let request = try await Task.detached {
            try thread.sendRequest(reply: reply, source: source, text: input, attachment: attachment, session: session)
        }.value
        guard generation == start else { throw CancellationError() }
        let data: Data
        let status: Int
        #if PAIGRAM_DEV
        (data, status) = try await fixtureReply(request)
        #else
        let response: URLResponse
        (data, response) = try await Self.transport.data(for: request)
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        #endif
        guard start == generation else { throw CancellationError() }
        if status == 401 || status == 403 { replySession = nil; return .signIn }
        struct Receipt: Decodable { let ok: Bool?; let state, message, error: String? }
        let receipt = try? JSONDecoder().decode(Receipt.self, from: data)
        guard (200..<300).contains(status), receipt?.ok == true else {
            throw PGFailure(receipt?.message ?? receipt?.error ?? "Delivery unknown. Check the conversation before resending.")
        }
        guard receipt?.state == "verified" else { return .unverified }
        if drafts[id] == input, attachments[id] == attachment, replyTargets[id]?.id == reply?.id {
            drafts[id] = nil
            attachments[id] = nil
            replyTargets[id] = nil
        }
        return .verified
    }

    @MainActor func read<T: Decodable>(_ path: String, _ query: [String:String] = [:]) async throws -> T {
        try JSONDecoder().decode(T.self, from: await fetch(path, query: query))
    }

    @MainActor func post(_ path: String, _ body: [String:Any]) async throws {
        let data = try await fetch(path, body: body)
        if let result = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
           result["answered"] as? Bool == false || result["error"] is String {
            throw PGFailure("The action was declined. Refresh and try again.")
        }
    }

    @MainActor func refreshNeeds() async throws {
        let rows: [PGNeed] = try await read("/needs")
        needs = rows
    }

    @MainActor func loadInbox(_ channel: String) async throws {
        let value: PGInbox = try await read("/phone/messages", ["channel":channel])
        inboxes[channel] = value
    }

    // Load each sparse box independently. A busy inbox can otherwise crowd it out of the first page.
    @MainActor func loadBox(_ folder: PGSpace) async {
        guard signedIn, [.archive, .spam, .muted].contains(folder) else { return }
        let start = generation
        let box = folder.channel
        guard !loading.contains(folder) else { return }
        loading.insert(folder)
        defer { if generation == start { loading.remove(folder) } }
        var pages = boxes[folder] ?? [:]
        var failed = false
        for source in PGSpace.channels + (standalone ? [.telegram] : []) {
            guard generation == start, !Task.isCancelled else { return }
            do {
                let page: PGInbox = try await read("/phone/messages", ["channel": source.channel, "box": box])
                pages[source.channel] = page
            } catch { failed = true }
        }
        guard generation == start else { return }
        boxes[folder] = pages
        if failed { failures.insert(folder) } else { failures.remove(folder) }
    }

    func markAllRead(_ space: PGSpace) {
        let unread = folderData.visible(space).filter { $0.canOrganize && $0.unread > 0 }
        configure { prefs in
            for row in unread { prefs.toggle(.unread, row: row) }
        }
    }

    func markRead(_ row: PGConversation) {
        guard row.unread > 0, row.source != .requests else { return }
        configure { $0.toggle(.unread, row: row) }
    }

    func configure(_ edit: (inout PGPreferences) -> Void) {
        var updated = preferences
        edit(&updated)
        preferences = updated
        #if !PAIGRAM_DEV
        if let value = try? JSONEncoder().encode(updated) { UserDefaults.standard.set(value, forKey: preferencesKey) }
        #endif
    }

    var folderData: PGFolderData {
        var rows = [PGConversation]()
        if signedIn {
            rows.append(PGConversation(source: .agents, destination: .agent(nil), preview: "Group chat"))
            rows.append(PGConversation(source: .agents, destination: .controls, preview: "System activity, routines and pause"))
            for agent in agents where agent.status != "closed" {
                let detail = [agent.status?.capitalized, agent.role ?? agent.brief].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                rows.append(PGConversation(source: .agents, destination: .agent(agent), preview: detail, last: agent.lastActive ?? 0))
            }
            for need in needs {
                rows.append(PGConversation(source: .requests, destination: .request(need, avatar: need.owner(in: agents)?.avatar), preview: PGRich.preview(need.question), last: need.createdAt, unread: 1))
            }
            for source in PGSpace.channels + (standalone ? [.telegram] : []) {
                let recent = inboxes[source.channel]?.threads ?? []
                let extra = [PGSpace.archive, .spam, .muted].flatMap { boxes[$0]?[source.channel]?.threads ?? [] }
                var seen = Set<String>()
                for thread in recent + extra where thread.channel == source.channel && seen.insert(thread.id).inserted {
                    rows.append(PGConversation(source: source, destination: .thread(thread), preview: PGRich.preview(thread.preview),
                        last: thread.last, unread: thread.unread, state: thread.state ?? PGThreadState()))
                }
            }
        }
        var connections = [PGSpace: PGInbox.Channel]()
        for source in PGSpace.channels {
            connections[source] = inboxes[source.channel]?.channels.first { $0.name == source.channel }
        }
        return PGFolderData(rows: rows.map { $0.applying(preferences) }, preferences: preferences, signedIn: signedIn, loading: loading, failures: failures, connections: connections)
    }

    @MainActor func refreshFolders(initial: Bool) async {
        guard signedIn else { return }
        let sources = PGSpace.sources.filter { $0 != .telegram || standalone }
        if initial { loading.formUnion(sources) }
        await withTaskGroup(of: Void.self) { group in
            let sparse = initial ? [PGSpace.archive] : Array(boxes.keys)
            for box in sparse {
                group.addTask { [weak self] in await self?.loadBox(box) }
            }
            for source in sources {
                group.addTask { [weak self] in await self?.refresh(source) }
            }
        }
    }

    @MainActor func refresh(_ source: PGSpace) async {
        if [.archive, .muted, .spam].contains(source) { await loadBox(source); return }
        let start = generation
        do {
            switch source {
            case .agents: agents = try await read("/agents")
            case .requests: try await refreshNeeds()
            default: try await loadInbox(source.channel)
            }
            failures.remove(source)
        } catch {
            guard generation == start, !Task.isCancelled else { return }
            failures.insert(source)
        }
        loading.remove(source)
    }

    private func portraitRequest(for destination: PGDestination) -> (key: NSString, path: String, query: [String: String])? {
        let key: String
        let path: String
        var query = [String:String]()
        if case .thread(let thread) = destination, let avatar = thread.avatar {
            key = [avatar.channel, avatar.account, avatar.peer].joined(separator: "\n")
            path = "/message-avatar"
            query = ["channel":avatar.channel,"account":avatar.account,"peer":avatar.peer]
        } else if let agent = destination.agentAvatar, let url = URL(string: agent, relativeTo: URL(string: Self.origin))?.absoluteURL,
                  url.host == "pai.desk.atmagaming.com", url.path.hasPrefix("/avatars/") {
            key = url.path
            path = url.path
        } else { return nil }
        return (key as NSString, path, query)
    }

    func cachedPortrait(for destination: PGDestination) -> NSImage? {
        guard let request = portraitRequest(for: destination) else { return nil }
        return portraits.object(forKey: request.key)
    }

    @MainActor func portrait(for destination: PGDestination) async -> NSImage? {
        guard let (key, path, query) = portraitRequest(for: destination) else { return nil }
        if let cached = portraits.object(forKey: key) { return cached }
        guard let data = try? await fetch(path, query: query), let image = NSImage(data: data) else { return nil }
        image.size = NSSize(width: 50, height: 50)
        portraits.setObject(image, forKey: key)
        return image
    }
}

/// The gesture and its completion must use identical distances, including when a swipe reverses.
struct PGRevealMetrics {
    static let cell: CGFloat = 50
    static let disc: CGFloat = 40
    let rowWidth: CGFloat
    let actionWidth: CGFloat
    var fullSwipe: CGFloat { max(actionWidth + 32, rowWidth * 0.68) }

    func stage(_ distance: CGFloat) -> Int {
        guard actionWidth > 0 else { return 0 }
        if distance >= fullSwipe { return 2 }
        return distance >= actionWidth / 2 ? 1 : 0
    }

    func progress(_ distance: CGFloat, index: Int) -> CGFloat {
        min(1, max(0, (distance - CGFloat(index) * Self.cell) / Self.cell))
    }
}

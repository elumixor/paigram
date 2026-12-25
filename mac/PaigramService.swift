import AppKit
import AuthenticationServices
import Combine
import Foundation
import Security

enum PGSpace: Int, CaseIterable, Identifiable {
    case agents, requests, email, whatsapp, more, telegram
    var id: Int { rawValue }
    var title: String { ["Agents", "Requests", "Email", "WhatsApp", "More", "Telegram"][rawValue] }
    var symbol: String { ["person.2.fill", "checklist", "envelope.fill", "phone.bubble.fill", "ellipsis.circle", "paperplane.fill"][rawValue] }
    var channel: String { self == .telegram ? "telegram" : self == .email ? "email" : self == .whatsapp ? "whatsapp" : "" }
}

struct PGInbox: Decodable {
    struct Channel: Decodable { let name, title: String }
    struct Avatar: Decodable { let channel, account, peer: String }
    struct Thread: Decodable, Identifiable {
        let key, title, preview, channel: String
        let unread: Int
        let last: Double
        let avatar: Avatar?
        var id: String { channel + ":" + key }
    }
    let channels: [Channel]
    let threads: [Thread]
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

struct PGAgent: Decodable, Identifiable {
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
struct PGNeed: Decodable, Identifiable {
    let id, from, question, kind: String
    let options: [String]
    let createdAt: Double
    let freeText: Bool?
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

enum PGDestination: Identifiable {
    case thread(PGInbox.Thread), agent(PGAgent?), request(PGNeed), controls
    var id: String {
        switch self {
        case .thread(let t): return t.id
        case .agent(let a): return "agent:" + (a?.slug ?? "*")
        case .request(let n): return "need:" + n.id
        case .controls: return "controls"
        }
    }
    var title: String {
        switch self {
        case .thread(let t): return t.title
        case .agent(let a): return a?.name ?? "All agents"
        case .request(let n): return n.from
        case .controls: return "Pai controls"
        }
    }
    var subtitle: String {
        switch self {
        case .thread(let t): return PGService.channelTitle(t.channel)
        case .agent(let a): return a?.role ?? "Pai"
        case .request: return "Request"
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

/// One session per Telegram account. Never send a device credential to a URL supplied by a message.
final class PGService: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    private static let origin = "https://pai.desk.atmagaming.com"
    private static let transport = URLSession(configuration: .ephemeral, delegate: PGNoRedirect(), delegateQueue: nil)
    private let account: String
    var standalone: Bool { account == "standalone" }
    @Published var space: PGSpace
    @Published var extra: String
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
    @Published var inboxes = [String: PGInbox]()
    @Published var answers = [String: String]()
    var drafts = [String: String]()
    var history = [String: [PGHistory.Message]]()
    var logs = [String: [PGLog]]()
    var onDisconnect: (() -> Void)?

    #if PAIGRAM_DEV
    var fixture: ((String, [String: String]) throws -> Data)?
    init(preview: Bool, live: Bool = false) {
        account = "standalone"
        space = .telegram
        extra = "linkedin"
        super.init()
        credential = live ? localDevice() : (preview ? "fixture" : nil)
        signedIn = credential != nil
    }
    #endif

    init(account: String, window: NSWindow) {
        self.account = account
        space = account == "standalone" ? .telegram : .agents
        extra = account == "standalone" ? "linkedin" : "telegram"
        self.window = window
        super.init()
        portraits.countLimit = 200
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
        inboxes = [:]
        history = [:]
        logs = [:]
        portraits.removeAllObjects()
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

    @MainActor func portrait(_ avatar: PGInbox.Avatar?, agent: String?) async -> NSImage? {
        let key: String
        let path: String
        var query = [String:String]()
        if let avatar {
            key = [avatar.channel, avatar.account, avatar.peer].joined(separator: "\n")
            path = "/message-avatar"
            query = ["channel":avatar.channel,"account":avatar.account,"peer":avatar.peer]
        } else if let agent, let url = URL(string: agent, relativeTo: URL(string: Self.origin))?.absoluteURL,
                  url.host == "pai.desk.atmagaming.com", url.path.hasPrefix("/avatars/") {
            key = url.path
            path = url.path
        } else { return nil }
        if let cached = portraits.object(forKey: key as NSString) { return cached }
        guard let data = try? await fetch(path, query: query), let image = NSImage(data: data) else { return nil }
        image.size = NSSize(width: 50, height: 50)
        portraits.setObject(image, forKey: key as NSString)
        return image
    }
}

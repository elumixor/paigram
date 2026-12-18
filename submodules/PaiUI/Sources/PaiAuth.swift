import AuthenticationServices
import Foundation
import PaiCallRecording
import PaiGlance
import Security
import TelegramCore
import UIKit

/// This phone's own credential for the box. The app ships with none: signing in opens the box's link page
/// (`/#/link`) in a web sign-in sheet, the person signed in there (Desk's Clerk account, on `PAI_ALLOWED`) links the
/// phone, and the box answers `paigram://pai-auth` with a device token that lives in the keychain. The token is
/// transport only: it never signs (this iPhone's device key does, `PaiApprove`). Signing out revokes it on the box,
/// which voids the keys bound to this device; a 401 means it was revoked elsewhere, so it is forgotten here too. Also
/// the pair sheet: a fresh sign-in's ticket for pairing this iPhone's key.
public enum PaiAuth {
    /// Posted on the main queue whenever the phone signs in or out.
    public static let didChange = Notification.Name("PaiAuth.didChange")

    private static let service = "pai.device-token"
    private static let account = "box"
    private static let callbackScheme = "paigram"
    private static let lock = NSLock()
    private static var cached: String??

    public static var token: String? {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        var value = readKeychain()
        #if targetEnvironment(simulator)
        // A simulator can be signed in from the command line: `SIMCTL_CHILD_PAI_DEVICE_TOKEN=pd_… xcrun simctl launch`.
        if value == nil, let injected = ProcessInfo.processInfo.environment["PAI_DEVICE_TOKEN"], injected.hasPrefix("pd_") {
            writeKeychain(injected)
            value = injected
        }
        #endif
        cached = .some(value)
        return value
    }

    public static var isSignedIn: Bool { token != nil }

    /// Hands the token to TelegramCore's box client (email and WhatsApp chats) and the notification extension.
    public static func apply() {
        CallRecordingLog.sink = { Logger.shared.log("PaiCallRecording", $0) }
        CallRecordingLog.log("uploader configured, signed in: \(token != nil)")
        if let token {
            // The unified inbox uses Messages. Keep the retired Gmail and WhatsApp pollers offline.
            if #available(iOS 16.0, *) { PaiBox.clear() }
            else { PaiBox.configure(baseURL: PaiSecrets.baseURL, token: token) }
            CallRecordingUploader.shared.configure(baseURL: PaiSecrets.baseURL, token: token, onUnauthorized: { PaiAuth.rejected(token) })
        } else {
            PaiBox.clear()
            CallRecordingUploader.shared.configure(baseURL: PaiSecrets.baseURL, token: nil, onUnauthorized: nil)
        }
        CallRecordingUploader.shared.retryPending()
        PaiNotificationAnswer.refreshConfig()
        PaiGlanceSync.shared.start()
    }

    @MainActor
    public static func signIn() async throws {
        let state = UUID().uuidString
        var components = URLComponents(string: PaiSecrets.baseURL)
        components?.path = "/"
        components?.fragment = "/link?" + Self.query(["state": state, "name": UIDevice.current.name])
        guard let url = components?.url else { throw PaiClientError(message: "Server address is not a valid URL") }
        let callback = try await PaiWebSheet.run(url: url, callbackScheme: callbackScheme)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard callback.host == "pai-auth", items.first(where: { $0.name == "state" })?.value == state,
              let token = items.first(where: { $0.name == "token" })?.value, token.hasPrefix("pd_") else {
            throw PaiClientError(message: "The box did not link this phone")
        }
        store(token)
    }

    /// A ticket for pairing this iPhone's key (`POST /device-keys`): `/link?pair=1` in a sheet without Safari's
    /// cookies, so the sign-in is a new one (the box mints a ticket only for a Clerk sign-in at most 5 minutes old),
    /// answered with `paigram://pai-auth?ticket=&expires=&state=`. The ticket is bound to `codeChallenge`'s verifier.
    @MainActor
    static func pairTicket(codeChallenge: String) async throws -> String {
        let state = Base64URL.encode(PKCE.randomBytes(16))
        guard let url = pairURL(base: PaiSecrets.baseURL, state: state, codeChallenge: codeChallenge) else {
            throw PaiClientError(message: "Server address is not a valid URL")
        }
        return try ticket(from: try await PaiWebSheet.run(url: url, callbackScheme: callbackScheme, cookies: .fresh), state: state)
    }

    static func pairURL(base: String, state: String, codeChallenge: String) -> URL? {
        guard var components = URLComponents(string: base) else { return nil }
        components.path = (components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path) + "/link"
        components.queryItems = [URLQueryItem(name: "pair", value: "1"), URLQueryItem(name: "state", value: state), URLQueryItem(name: "code_challenge", value: codeChallenge)]
        components.fragment = nil
        return components.url
    }

    /// The ticket a pair sheet's callback carries; its `state` must be the one this phone sent.
    static func ticket(from callback: URL, state: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first(where: { $0.name == name })?.value }
        guard callback.scheme == callbackScheme, callback.host == "pai-auth", value("state") == state else {
            throw PaiClientError(message: "The sign-in page returned another request: pair again")
        }
        guard let ticket = value("ticket"), !ticket.isEmpty else { throw PaiClientError(message: "The sign-in page returned no ticket") }
        return ticket
    }

    /// Revokes the token on the box (best effort) and forgets it here.
    public static func signOut() {
        if let token, let url = URL(string: PaiSecrets.baseURL + "/auth/devices/self") {
            var request = URLRequest(url: url)
            request.httpMethod = "DELETE"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            URLSession.shared.dataTask(with: request).resume()
        }
        store(nil)
    }

    /// The box refused the token: it was revoked, or its person is no longer allowed.
    static func rejected(_ token: String) {
        guard self.token == token else { return }
        store(nil)
    }

    private static func store(_ token: String?) {
        lock.lock()
        writeKeychain(token)
        cached = .some(token)
        lock.unlock()
        DispatchQueue.main.async {
            apply()
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    private static func query(_ items: [String: String]) -> String {
        var components = URLComponents()
        components.queryItems = items.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components.percentEncodedQuery ?? ""
    }

    // MARK: Keychain

    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private static func readKeychain() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func writeKeychain(_ token: String?) {
        SecItemDelete(baseQuery as CFDictionary)
        guard let token, let data = token.data(using: .utf8) else { return }
        var item = baseQuery
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// Whose cookies a web sign-in sheet starts with.
enum PaiWebSheetCookies {
    /// Safari's: a phone already signed in to Desk only confirms.
    case shared
    /// None: he signs in inside the sheet, every time (the pair sheet: the box takes only a fresh sign-in).
    case fresh
}

/// `ASWebAuthenticationSession` as one async call; by default it shares Safari's cookies, so a phone already signed in
/// to Desk only confirms (`cookies: .fresh` = a sheet of its own, where he signs in anew). Also how a mailbox is connected (Google's consent, answered with `paigram://pai-mailbox`).
final class PaiWebSheet: NSObject, ASWebAuthenticationPresentationContextProviding {
    private static var running: PaiWebSheet?
    private var session: ASWebAuthenticationSession?

    @MainActor
    static func run(url: URL, callbackScheme: String, cookies: PaiWebSheetCookies = .shared) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let signIn = PaiWebSheet()
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callback, error in
                running = nil
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: CancellationError())
                } else {
                    continuation.resume(throwing: error ?? PaiClientError(message: "Sign-in failed"))
                }
            }
            session.presentationContextProvider = signIn
            session.prefersEphemeralWebBrowserSession = cookies == .fresh
            signIn.session = session
            running = signIn
            if !session.start() {
                running = nil
                continuation.resume(throwing: PaiClientError(message: "Could not open the sign-in sheet"))
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first ?? ASPresentationAnchor()
    }
}

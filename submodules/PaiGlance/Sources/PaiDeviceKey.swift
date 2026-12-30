import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// pai's device-key format (pai's docs/device-keys.md, `protocol/device-key.ts`): a P-256 key in this iPhone's or this
/// Watch's Secure Enclave signs each approval as a WebAuthn assertion that this app builds itself. The rpId, both
/// origins and every byte are fixed here and never taken from the box: pai, root's `apply`, the secrets holder and the
/// kill switch rebuild the same bytes and compare them byte for byte.
public enum PaiDeviceKey {
    public static let rpId = "pai.desk.atmagaming.com"
    public static let origin = "https://pai.desk.atmagaming.com"
    /// The kill switch's Resume only; pai, root and the holder refuse it.
    public static let killswitchOrigin = "https://killswitch.pai.desk.atmagaming.com"

    /// A P-256 SPKI DER less its 64 bytes of X‖Y: the algorithm, the bit string's header and the uncompressed point's 04.
    private static let spkiPrefix = Data([
        0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d,
        0x03, 0x01, 0x07, 0x03, 0x42, 0x00, 0x04,
    ])
    /// User present and verified; no attested data, no extensions, not backed up.
    private static let flags: UInt8 = 0x05

    /// Whether `spki` is a P-256 public key as pai takes it: SPKI DER, exactly 91 bytes.
    public static func isKey(spki: Data) -> Bool {
        spki.count == spkiPrefix.count + 64 && spki.prefix(spkiPrefix.count) == spkiPrefix
    }

    /// base64url(sha256(SPKI DER)[0:16]): the credential id in every verifier.
    public static func keyId(spki: Data) -> String {
        Base64URL.encode(Data(SHA256.hash(data: spki).prefix(16)))
    }

    /// The first 20 hex digits of sha256(SPKI DER) in groups of 4, as every device shows it: `3f9a 12c0 77be 4d01 9e2a`.
    public static func fingerprint(spki: Data) -> String {
        let hex = SHA256.hash(data: spki).prefix(10).map { String(format: "%02x", $0) }.joined()
        return stride(from: 0, to: hex.count, by: 4).map { start in
            let from = hex.index(hex.startIndex, offsetBy: start)
            return String(hex[from..<hex.index(from, offsetBy: 4)])
        }.joined(separator: " ")
    }

    /// sha256(rpId) ‖ flags 05 ‖ counter 0: 37 bytes. The counter stays 0, so the device keeps no state.
    public static func authenticatorData() -> Data {
        Data(SHA256.hash(data: Data(rpId.utf8))) + Data([flags, 0, 0, 0, 0])
    }

    /// `{"type":"webauthn.get","challenge":"…","origin":"…","crossOrigin":false}` in this key order, no spaces.
    public static func clientDataJSON(challenge: Data, origin: String = origin) -> Data {
        Data(#"{"type":"webauthn.get","challenge":"\#(Base64URL.encode(challenge))","origin":"\#(origin)","crossOrigin":false}"#.utf8)
    }

    /// What a key signs for `challenge` at `origin`: authenticatorData ‖ sha256(clientDataJSON).
    public static func signedBytes(challenge: Data, origin: String = origin) -> Data {
        authenticatorData() + Data(SHA256.hash(data: clientDataJSON(challenge: challenge, origin: origin)))
    }
}

/// One assertion as pai, root, the holder and the kill switch take it: every value base64url without padding.
public struct PaiAssertion: Codable, Equatable {
    public let id: String
    public let clientDataJSON: String
    public let authenticatorData: String
    public let signature: String

    /// The assertion of the key `spki` over `challenge` at `origin`, `signature` being its DER signature of
    /// `PaiDeviceKey.signedBytes`.
    public init(spki: Data, challenge: Data, origin: String = PaiDeviceKey.origin, signature: Data) {
        id = PaiDeviceKey.keyId(spki: spki)
        clientDataJSON = Base64URL.encode(PaiDeviceKey.clientDataJSON(challenge: challenge, origin: origin))
        authenticatorData = Base64URL.encode(PaiDeviceKey.authenticatorData())
        self.signature = Base64URL.encode(signature)
    }

    /// The assertion as a JSON object, for clients that send `Any` bodies.
    public var json: [String: String] {
        ["id": id, "clientDataJSON": clientDataJSON, "authenticatorData": authenticatorData, "signature": signature]
    }
}

/// This device's key: one per device and kind (`phone`, `watch`), made in the Secure Enclave with `.userPresence`
/// (Face ID or the passcode; on the Watch its passcode or wrist unlock) and `WhenPasscodeSetThisDeviceOnly`. Its wrapped
/// blob, useless off this device, is a ThisDeviceOnly keychain item (`pai.devicekey`, account `phone` or `watch`) in an
/// access group no extension holds, named in every query so an item in a shared group is never read or deleted as the
/// key: on the iPhone the app's default group, its own application identifier (Paigram declares no
/// keychain-access-groups); on the Watch `<team>.<watch id>.devicekey`, which only the Watch app's entitlements name
/// (`prebuilt_watchos_build.sh`), its default group being the one it shares with its complications. A stored key that does not load is never made again by itself: only `replace`
/// (an explicit pairing) does. Every signature asks anew, with a new `LAContext` and no reuse. The simulator has no
/// Secure Enclave: a software key stands in there, which pai cannot tell from a real one, so a simulator is never paired
/// on the box.
public struct PaiDeviceKeyStore {
    public enum Account: String {
        case phone, watch
    }

    public enum KeyError: LocalizedError, Equatable {
        case noPasscode
        case unreadable
        case noKey
        case cancelled
        case keychain(OSStatus)
        case refused(String)

        public var errorDescription: String? {
            switch self {
            case .noPasscode: return "This device can't make a secure key: set a passcode first."
            case .unreadable: return "This device's key can't be used any more: pair it again."
            case .noKey: return "This device holds no key yet: pair it first."
            #if os(watchOS)
            case .cancelled: return "Cancelled. Nothing was signed."
            #else
            case .cancelled: return "Face ID cancelled. Nothing was signed."
            #endif
            case let .keychain(status): return "The keychain refused this device's key (\(status))."
            case let .refused(reason): return reason
            }
        }
    }

    public static let phone = PaiDeviceKeyStore(account: .phone)
    public static let watch = PaiDeviceKeyStore(account: .watch)

    private static let service = "pai.devicekey"
    public let account: Account

    /// The stored key's public half (SPKI DER); nil when none was made. Throws when one is stored but will not load.
    public func publicKey() throws -> Data? {
        try read().map { try Self.load($0, context: nil).publicKey.derRepresentation }
    }

    /// The stored key's public half, made now when none is stored. A stored key that will not load throws.
    public func make() throws -> Data {
        if let spki = try publicKey() { return spki }
        return try create()
    }

    /// A new key in place of whatever is stored: only for a pairing he asked for.
    public func replace() throws -> Data {
        SecItemDelete(try query() as CFDictionary)
        return try create()
    }

    /// The stored key's assertion over `challenge` at `origin`, after Face ID (or the passcode) with `reason`.
    public func assert(challenge: Data, origin: String = PaiDeviceKey.origin, reason: String) async throws -> PaiAssertion {
        try await assert(origin: origin, reason: reason) { challenge }
    }

    /// The user already reviewed the card and tapped Approve. Start Face ID immediately while the
    /// server prepares the challenge. Only this tap can use the context, and both checks must succeed.
    public func assert(origin: String = PaiDeviceKey.origin, reason: String, challenge: @escaping () async throws -> Data) async throws -> PaiAssertion {
        guard let blob = try read() else { throw KeyError.noKey }
        let context = LAContext()
        defer { context.invalidate() }
        let challenge = try await Self.authorize(challenge: challenge) {
            #if !targetEnvironment(simulator)
            do {
                _ = try await context.evaluateAccessControl(try Self.accessControl(), operation: .useKeySign, localizedReason: reason)
            } catch let error as LAError {
                switch error.code {
                case .userCancel, .appCancel, .systemCancel: throw KeyError.cancelled
                case .passcodeNotSet: throw KeyError.noPasscode
                default: throw KeyError.refused(error.localizedDescription)
                }
            }
            #endif
        }
        let key = try Self.load(blob, context: context)
        let signature = try key.signature(for: PaiDeviceKey.signedBytes(challenge: challenge, origin: origin))
        return PaiAssertion(spki: key.publicKey.derRepresentation, challenge: challenge, origin: origin, signature: signature.derRepresentation)
    }

    static func authorize(challenge: @escaping () async throws -> Data, authenticate: () async throws -> Void) async throws -> Data {
        try Task.checkCancellation()
        async let pending = challenge()
        try await authenticate()
        let value = try await pending
        try Task.checkCancellation()
        return value
    }

    // MARK: Key

    #if targetEnvironment(simulator)
    private typealias Key = P256.Signing.PrivateKey

    private static func load(_ blob: Data, context: LAContext?) throws -> Key {
        guard let key = try? Key(rawRepresentation: blob) else { throw KeyError.unreadable }
        return key
    }

    private func create() throws -> Data {
        let key = Key()
        try write(key.rawRepresentation)
        return key.publicKey.derRepresentation
    }
    #else
    private typealias Key = SecureEnclave.P256.Signing.PrivateKey

    private static func load(_ blob: Data, context: LAContext?) throws -> Key {
        guard let key = try? Key(dataRepresentation: blob, authenticationContext: context) else { throw KeyError.unreadable }
        return key
    }

    private func create() throws -> Data {
        guard SecureEnclave.isAvailable, let key = try? Key(accessControl: try Self.accessControl()) else { throw KeyError.noPasscode }
        try write(key.dataRepresentation)
        return key.publicKey.derRepresentation
    }

    private static func accessControl() throws -> SecAccessControl {
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, [.privateKeyUsage, .userPresence], nil) else {
            throw KeyError.noPasscode
        }
        return access
    }
    #endif

    // MARK: Keychain

    private func query() throws -> [String: Any] {
        let group = try Self.defaultGroup()
        return [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service, kSecAttrAccount as String: account.rawValue,
            kSecAttrAccessGroup as String: account == .watch ? group + ".devicekey" : group,
        ]
    }

    private static let probeLock = NSLock()
    private static var probedGroup: String?

    /// The app's default access group (the first of its keychain-access-groups, else its application identifier), as
    /// the keychain stamps it on a probe item; kept once read.
    private static func defaultGroup() throws -> String {
        probeLock.lock()
        defer { probeLock.unlock() }
        if let probedGroup { return probedGroup }
        let probe: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service + ".probe", kSecAttrAccount as String: "group"]
        var item = probe
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecReturnAttributes as String] = true
        SecItemDelete(probe as CFDictionary)
        var result: AnyObject?
        let status = SecItemAdd(item as CFDictionary, &result)
        SecItemDelete(probe as CFDictionary)
        guard status == errSecSuccess, let group = (result as? [String: Any])?[kSecAttrAccessGroup as String] as? String else {
            throw KeyError.keychain(status)
        }
        probedGroup = group
        return group
    }

    /// nil only when no key is stored: any other keychain failure throws, so a locked keychain never reads as "no key".
    private func read() throws -> Data? {
        var query = try self.query()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeyError.keychain(status) }
        return data
    }

    private func write(_ blob: Data) throws {
        let query = try self.query()
        var item = query
        item[kSecValueData as String] = blob
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        SecItemDelete(query as CFDictionary)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeyError.keychain(status) }
    }
}

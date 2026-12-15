import CryptoKit
import Foundation
import PaiGlance
import TelegramCore
import UIKit

/// The one approve flow on this iPhone (pai's docs/device-keys.md). Every card, whoever asked it (an agent's op, a
/// browser step, a root script, a datovka send, pai's own unlock, standing grant, sensitive edit and Watch key), is
/// approved by `approve(hash)`: it opens the card's screen (`PaiChangeController`), which runs the checks before Face ID
/// (`review`: the record hashes to the card, the card waits, its kind is known, then the screenshot, the script and its
/// keys, the datovka files or the Watch key it names), shows what the record says, and only on its Approve button taps
/// (`POST /changes/<hash>/tap`), asks Face ID and posts the assertion (`sign`). The tap follows the screen: reading a
/// long script never outlasts the tap's two minutes. Denying needs no key. Also here: the unlock request, pairing this
/// iPhone (a fresh sign-in's ticket, then the key and its proof) and the Watch (its key and proof relayed, then its
/// `pai:key` card approved here), and the kill switch's Resume, which talks to the unit itself.
@available(iOS 16.0, *)
@MainActor
public enum PaiApprove {
    private static let client = PaiClient()
    /// The cards whose screen is on view: their push shows no banner.
    private static var open: Set<String> = []
    /// The Watch key this iPhone relayed in the pairing under way: its `pai:key` card must name exactly it.
    private static var relayedWatchKey: String?

    public static func isOpen(_ hash: String) -> Bool { open.contains(hash) }

    /// Posted on the main thread when a card's screen closes, approved or not: what shows keys or the unlock reloads.
    public static let cardClosed = Notification.Name("pai.approve.cardClosed")

    // MARK: Approving

    /// Opens card `hash`'s screen; true once he approved it there, false when he closed it or it could not be shown.
    @discardableResult
    public static func approve(_ hash: String) async -> Bool {
        await withCheckedContinuation { continuation in
            PaiChangeController(hash: hash) { continuation.resume(returning: $0) }.show()
        }
    }

    public static func deny(_ hash: String) async throws {
        guard PaiChangeCheck.isHash(hash) else { throw PaiChangeCheck.Failure.wrongChange }
        _ = try await client.call(JSONValue.self, PaiChangePath.deny(hash), method: "POST", body: [String: String]())
    }

    static func opened(_ hash: String) { open.insert(hash) }

    /// The card's screen closed: its datovka files go.
    static func closed(_ hash: String) {
        open.remove(hash)
        NotificationCenter.default.post(name: cardClosed, object: nil)
        let directory = filesDirectory(hash)
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            Logger.shared.log("PaiApprove", "kept \(directory.lastPathComponent)'s files: \(error.localizedDescription)")
        }
    }

    /// The card fetched and checked, with what its kind needs fetched and checked too; throws why it is refused.
    static func review(_ hash: String) async throws -> PaiReview {
        guard PaiChangeCheck.isHash(hash) else { throw PaiChangeCheck.Failure.wrongChange }
        let change = try await client.call(PaiChange.self, PaiChangePath.card(hash))
        guard let record = change.record else { throw PaiChangeCheck.Failure.forged }
        let kind = try PaiChangeCheck.check(requested: hash, hash: change.hash, status: change.status, record: record)
        let extra: PaiReview.Extra
        switch kind {
        case .browser: extra = try await screenshot(hash, record: record)
        case .root: extra = try await script(hash, record: record, vet: change.vet)
        case .datovka: extra = .files(try await files(hash, args: record["args"]))
        case .card:
            if PaiChangeCheck.paiOp(record) == "key" { try checkWatchKey(record) }
            extra = .none
        }
        return PaiReview(change: change, kind: kind, record: record, binding: PaiChangeFormat.binding(kind: kind, record: record), extra: extra)
    }

    /// Taps with this iPhone's key, rebuilds the challenge from the record and the tap, signs after Face ID, posts it.
    static func sign(_ review: PaiReview) async throws {
        let store = PaiDeviceKeyStore.phone
        guard let spki = try store.publicKey() else { throw PaiDeviceKeyStore.KeyError.noKey }
        let hash = review.change.hash
        let tap = try await client.call(PaiTap.self, PaiChangePath.tap(hash), method: "POST", body: ["keyId": PaiDeviceKey.keyId(spki: spki)])
        let challenge = try PaiChangeCheck.challenge(kind: review.kind, hash: hash, record: review.record, tap: tap)
        let assertion = try await store.assert(challenge: challenge, reason: PaiChangeFormat.reason(review.binding))
        _ = try await client.call(JSONValue.self, PaiChangePath.approve(hash), method: "POST", body: ["assertion": assertion.json])
    }

    private static func screenshot(_ hash: String, record: PaiCanonical.Value) async throws -> PaiReview.Extra {
        let data = try await client.data(PaiChangePath.screenshot(hash))
        guard sha256(data) == record["screenshot"]?.string, let image = UIImage(data: data) else {
            throw PaiApproveError("The screenshot is not the one the card names.")
        }
        return .screenshot(image)
    }

    /// A root card's kept script, hashing to the card's sha256: pai's pin script as its keys (each this iPhone, one that
    /// approves already, or a new one), any other as its text.
    private static func script(_ hash: String, record: PaiCanonical.Value, vet: PaiChange.Vet?) async throws -> PaiReview.Extra {
        let data = try await client.data(PaiChangePath.script(hash))
        guard sha256(data) == record["args"]?["sha256"]?.string else { throw PaiApproveError("The script is not the one the card names.") }
        if record["args"]?["name"]?.string == PaiPins.name {
            guard let keys = PaiPins.keys(in: data) else { throw PaiApproveError("This is not pai's iPhone confirmation: do not approve it.") }
            let mine = try PaiDeviceKeyStore.phone.publicKey()
            // Which approve already is the box's word, shown only as a label: what is signed is the script's keys.
            let approving = Set(((try? await Self.keys()) ?? []).filter { $0.pinned == true }.map(\.id))
            return .pins(keys.map {
                PaiReview.Pin(id: $0.id, fingerprint: PaiDeviceKey.fingerprint(spki: $0.spki), thisIPhone: $0.spki == mine, approves: approving.contains($0.id))
            })
        }
        guard let text = String(data: data, encoding: .utf8) else { throw PaiApproveError("The script is not text.") }
        return .script(lines: text.components(separatedBy: "\n").map(PaiChangeFormat.escaped), vet: vet)
    }

    /// Each file of a datovka card, hashing to its sha256, kept for QuickLook until the screen closes.
    private static func files(_ hash: String, args: PaiCanonical.Value?) async throws -> [PaiReview.File] {
        let directory = filesDirectory(hash)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var files: [PaiReview.File] = []
        for file in args?["files"]?.array ?? [] {
            guard let name = file["name"]?.string, let sha = file["sha256"]?.string, PaiChangeCheck.isHash(sha) else {
                throw PaiChangeCheck.Failure.malformed("a file without its name or sha256")
            }
            let data = try await client.data(PaiChangePath.datovkaFile(hash, sha256: sha))
            guard sha256(data) == sha else { throw PaiApproveError("\(PaiChangeFormat.escaped(name)) is not the file the card names.") }
            let url = directory.appendingPathComponent("\(sha.prefix(8))-\((name as NSString).lastPathComponent)")
            try data.write(to: url)
            files.append(PaiReview.File(id: sha, name: name, url: url))
        }
        return files
    }

    private static func checkWatchKey(_ record: PaiCanonical.Value) throws {
        guard let key = record["args"]?["publicKey"]?.string, key == relayedWatchKey else {
            throw PaiApproveError("Not from your Watch: this card names a key this iPhone did not relay.")
        }
    }

    private static func filesDirectory(_ hash: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("pai-datovka/\(hash)", isDirectory: true)
    }

    private static func sha256(_ data: Data) -> String { PaiChangeCheck.hex(SHA256.hash(data: data)) }

    /// What to tell him of a failed call: the box's code in his words, else the error's own text.
    static func words(_ error: Error) -> String {
        if let error = error as? PaiClientError, let code = error.code.flatMap(PaiSignCode.init) { return code.words(box: error.message) }
        return error.localizedDescription
    }

    // MARK: Requests

    static func unlockState() async throws -> PaiUnlockState { try await client.call(PaiUnlockState.self, "/unlock") }

    /// Asks for `minutes` of unlocked commands: the box raises a `pai:unlock` card, approved here at once.
    static func requestUnlock(minutes: Int) async throws -> Bool {
        let posted = try await client.call(PaiPosted.self, "/unlock", method: "POST", body: ["minutes": minutes])
        return await approve(posted.hash)
    }

    static func lock() async throws -> PaiUnlockState {
        try await client.call(PaiUnlockState.self, "/lock", method: "POST", body: [String: String]())
    }

    static func keys() async throws -> [PaiDeviceKeyRow] { try await client.call([PaiDeviceKeyRow].self, "/device-keys") }

    /// Asks the box for the card that confirms the paired iPhones on the approving one (`POST /device-keys/pins`, the
    /// same card while it waits): true when one waits, false when every paired iPhone approves already; throws the box's
    /// refusal (`nothing-pinned`: no iPhone approves to confirm it).
    static func confirmIPhones() async throws -> Bool {
        let answer = try await client.call(JSONValue.self, "/device-keys/pins", method: "POST", body: [String: String]())
        return answer["pinned"]?.bool != true
    }

    // MARK: Pairing

    /// Pairs this iPhone's key: its key (made now when none is stored; a stored one that no longer loads is replaced,
    /// since he asked), a fresh sign-in's ticket, then the key with its proof (one more Face ID: it proves this iPhone
    /// builds the bytes pai verifies). The key signs nothing until it is pinned.
    static func pair() async throws {
        let store = PaiDeviceKeyStore.phone
        let spki: Data
        do {
            spki = try store.make()
        } catch PaiDeviceKeyStore.KeyError.unreadable {
            spki = try store.replace()
        }
        let verifier = PKCE.makeVerifier()
        let ticket = try await PaiAuth.pairTicket(codeChallenge: PKCE.challenge(for: verifier))
        let publicKey = Base64URL.encode(spki)
        let proof = try await store.assert(challenge: PaiChangeCheck.proofChallenge(publicKey: publicKey), reason: "Pair this iPhone with pai")
        _ = try await client.call(JSONValue.self, "/device-keys", method: "POST", body: [
            "publicKey": publicKey, "kind": "iphone", "proof": proof.json, "ticket": ticket, "code_verifier": verifier,
        ])
    }

    /// Pairs the paired Apple Watch's key: the Watch makes it and its proof, this iPhone relays both, and the `pai:key`
    /// card that follows is approved here, checked against the key relayed. True once approved.
    static func pairWatch() async throws -> Bool {
        let watch = try await PaiGlanceSync.shared.watchKey()
        let posted = try await client.call(PaiPosted.self, "/device-keys", method: "POST", body: ["publicKey": watch.publicKey, "kind": "watch", "proof": watch.proof.json])
        relayedWatchKey = watch.publicKey
        defer { relayedWatchKey = nil }
        return await approve(posted.hash)
    }

    // MARK: Kill switch

    static func pauseState() async throws -> PaiPauseState { try await client.call(PaiPauseState.self, "/pause") }

    /// Resumes the kill switch: the unit's own challenge (`/killswitch/*` is the unit's, never the daemon's; no token),
    /// signed for the kill switch's origin, and only while the unit pins this iPhone's key.
    static func resume() async throws {
        struct Challenge: Decodable {
            let challengeId: String
            let challenge: String
            let rpId: String
            let allow: [String]

            enum CodingKeys: String, CodingKey {
                case challengeId = "challenge_id", challenge, rpId, allow
            }
        }
        let store = PaiDeviceKeyStore.phone
        guard let spki = try store.publicKey() else { throw PaiDeviceKeyStore.KeyError.noKey }
        let issued = try JSONDecoder().decode(Challenge.self, from: try await killSwitch("/killswitch/challenge", body: [String: String]()))
        guard issued.rpId == PaiDeviceKey.rpId, let challenge = Base64URL.decode(issued.challenge), challenge.count == 32 else {
            throw PaiApproveError("The kill switch sent a malformed challenge.")
        }
        guard issued.allow.contains(PaiDeviceKey.keyId(spki: spki)) else {
            throw PaiApproveError("The kill switch does not know this iPhone yet: confirm it on your other iPhone, then resume.")
        }
        let assertion = try await store.assert(challenge: challenge, origin: PaiDeviceKey.killswitchOrigin, reason: "Resume all of pai's work")
        _ = try await killSwitch("/killswitch/resume", body: ["challenge_id": issued.challengeId, "assertion": assertion.json])
    }

    /// A POST to the kill switch's unit, which dev's Caddy routes on pai's host; it answers by status alone.
    private static func killSwitch(_ path: String, body: [String: Any]) async throws -> Data {
        guard let url = URL(string: PaiSecrets.baseURL + path) else { throw PaiClientError(message: "Server address is not a valid URL") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return data
        case 403: throw PaiApproveError("The kill switch refused this signature.")
        case 429: throw PaiApproveError("The kill switch is locked after too many tries: root resumes it on the box (pai-killswitch resume).")
        default: throw PaiApproveError("The kill switch is down or busy: try again.")
        }
    }
}

/// A card as its screen shows it: checked, its lines built from the record, and what its kind fetched and checked.
@available(iOS 16.0, *)
struct PaiReview {
    enum Extra {
        case none
        case screenshot(UIImage)
        case script(lines: [String], vet: PaiChange.Vet?)
        /// pai's device-pins script: each iPhone it lets approve, this one or another.
        case pins([Pin])
        case files([File])
    }

    struct Pin: Identifiable, Equatable {
        let id: String
        let fingerprint: String
        let thisIPhone: Bool
        /// The box says it approves already (not new in this card).
        let approves: Bool
    }

    struct File: Identifiable, Equatable {
        /// Its sha256.
        let id: String
        let name: String
        let url: URL
    }

    let change: PaiChange
    let kind: PaiSignKind
    let record: PaiCanonical.Value
    let binding: PaiBinding
    let extra: Extra
}

/// Why this iPhone refuses a card before Face ID.
struct PaiApproveError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

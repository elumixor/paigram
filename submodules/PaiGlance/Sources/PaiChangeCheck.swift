import CryptoKit
import Foundation

/// What a device checks and shows before Face ID signs a change card (pai's docs/device-keys.md, "What the device checks
/// before Face ID"), the same on the iPhone and the Watch: the card's record hashes to the card, the kind comes from the
/// record (`signKind`), a browser task's grant is well formed (`PaiGrant.problem`), the challenge is rebuilt here from
/// the record and the tap, and the screen's lines are built from the record alone (`PaiChangeFormat`), never from the
/// box's words about it.
public enum PaiChangeCheck {
    public enum Failure: LocalizedError, Equatable {
        case wrongChange
        case forged
        case notPending(String)
        case unknownKind
        case malformed(String)
        case clock

        public var errorDescription: String? {
            switch self {
            case .wrongChange: return "The box returned another card than the one asked for."
            case .forged: return "This card's record does not hash to it: nothing was signed."
            case let .notPending(status): return "This card is \(status), not waiting."
            case .unknownKind: return "This app does not know what this card signs: update Paigram."
            case let .malformed(what): return "This card is malformed: \(what)."
            case .clock: return "The box's clock and this device's differ by over 2 minutes: nothing was signed."
            }
        }
    }

    /// How far the tap's `issuedAt` of a root card may be from this device's clock.
    static let issuedAtSkew: TimeInterval = 120

    /// A change hash: 64 lowercase hex digits.
    public static func isHash(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    /// sha256 of the record's canonical JSON, lowercase hex: the change hash.
    public static func hashOf(_ record: PaiCanonical.Value) -> String {
        hex(SHA256.hash(data: PaiCanonical.encode(record)))
    }

    /// The first checks: the card is the one asked for, its record hashes to it, it is pending, its kind is known and a
    /// grant is well formed.
    public static func check(requested: String, hash: String, status: String, record: PaiCanonical.Value?) throws -> PaiSignKind {
        guard isHash(requested), hash == requested else { throw Failure.wrongChange }
        guard let record, hashOf(record) == hash else { throw Failure.forged }
        guard status == "pending" else { throw Failure.notPending(status) }
        guard let kind = signKind(record) else { throw Failure.unknownKind }
        if kind == .grant {
            let problem = PaiGrant.of(record).map(PaiGrant.problem) ?? "no args"
            guard problem.isEmpty else { throw Failure.malformed(problem) }
        }
        return kind
    }

    /// The verifier a record goes to, from the record alone: a browser task's grant, root's `apply`, a datovka send, or
    /// any other op (pai verifies it). nil for anything else: refused.
    public static func signKind(_ record: PaiCanonical.Value) -> PaiSignKind? {
        guard record["kind"] == .string("op"), let connector = record["connector"]?.string, let op = record["op"]?.string else { return nil }
        switch (connector, op) {
        case ("pai-root", "apply"): return .root
        case ("secrets", "datovka_send"): return .datovka
        case (PaiGrant.connector, PaiGrant.op): return .grant
        default: return .card
        }
    }

    /// pai's own card for op `op` (`pai:<op>`): its op, else nil.
    public static func paiOp(_ record: PaiCanonical.Value) -> String? {
        record["kind"] == .string("op") && record["connector"] == .string("pai") ? record["op"]?.string : nil
    }

    /// A key of `key` kind may sign a card of `kind` (pai's `kindSigns`): an iPhone key every kind, a Watch or Mac key only
    /// `card` and `grant`.
    public static func keySigns(_ key: PaiKeyKind, _ kind: PaiSignKind) -> Bool {
        key == .iphone || kind == .card || kind == .grant
    }

    /// The Watch signs a record of kind `card` or `grant` only.
    public static func watchSigns(_ record: PaiCanonical.Value) -> Bool {
        signKind(record).map { keySigns(.watch, $0) } ?? false
    }

    /// The 32 bytes the assertion signs, rebuilt from the record and the tap.
    public static func challenge(kind: PaiSignKind, hash: String, record: PaiCanonical.Value, tap: PaiTap, now: Date = Date()) throws -> Data {
        switch kind {
        case .grant:
            guard let nonce = tap.nonce, !nonce.isEmpty else { throw Failure.malformed("the tap gave no nonce") }
            return try PaiGrant.challenge(record: record, nonce: nonce)
        case .card:
            guard let nonce = tap.nonce, !nonce.isEmpty else { throw Failure.malformed("the tap gave no nonce") }
            return cardChallenge(hash: hash, nonce: nonce)
        case .datovka:
            guard let nonce = tap.nonce, !nonce.isEmpty else { throw Failure.malformed("the tap gave no nonce") }
            guard let args = record["args"], let challenge = datovkaChallenge(args: args, nonce: nonce) else { throw Failure.malformed("no box, recipient, subject or files") }
            return challenge
        case .root:
            guard let issuedAt = tap.issuedAt else { throw Failure.malformed("the tap gave no issuedAt") }
            guard abs(Double(issuedAt) - now.timeIntervalSince1970) <= issuedAtSkew else { throw Failure.clock }
            guard let signed = rootRecord(record, issuedAt: issuedAt) else { throw Failure.malformed("no args") }
            return Data(SHA256.hash(data: PaiCanonical.encode(signed)))
        }
    }

    /// sha256 of `pai-card\n<hash>\n<nonce>`: a tagged string, so it is never a challenge root or the holder takes.
    public static func cardChallenge(hash: String, nonce: String) -> Data {
        Data(SHA256.hash(data: Data("pai-card\n\(hash)\n\(nonce)".utf8)))
    }

    /// record′ of a root card: the record with `args.issued_at` = the tap's.
    public static func rootRecord(_ record: PaiCanonical.Value, issuedAt: Int64) -> PaiCanonical.Value? {
        guard var fields = record.object, var args = fields["args"]?.object else { return nil }
        args["issued_at"] = .int(issuedAt)
        fields["args"] = .object(args)
        return .object(fields)
    }

    /// The holder's own challenge of a datovka send: sha256 of canonical {box, files [{name, sha256}], nonce, op,
    /// recipient, subject}.
    public static func datovkaChallenge(args: PaiCanonical.Value, nonce: String) -> Data? {
        guard let box = args["box"]?.string, let recipient = args["box_id"]?.string, let subject = args["subject"]?.string,
              let files = args["files"]?.array, !files.isEmpty else { return nil }
        var named: [PaiCanonical.Value] = []
        for file in files {
            guard let name = file["name"]?.string, let sha = file["sha256"]?.string else { return nil }
            named.append(.object(["name": .string(name), "sha256": .string(sha)]))
        }
        let fields: PaiCanonical.Value = .object([
            "box": .string(box), "files": .array(named), "nonce": .string(nonce), "op": .string("datovka_send"),
            "recipient": .string(recipient), "subject": .string(subject),
        ])
        return Data(SHA256.hash(data: PaiCanonical.encode(fields)))
    }

    /// The pairing proof's challenge: sha256 of `pai-device-key\n<publicKey as sent>`, signed by the new key itself.
    public static func proofChallenge(publicKey: String) -> Data {
        Data(SHA256.hash(data: Data("pai-device-key\n\(publicKey)".utf8)))
    }

    public static func hex<D: Sequence>(_ bytes: D) -> String where D.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// Who verifies a card's signature, decided by its record (`PaiChangeCheck.signKind`).
public enum PaiSignKind: String, Equatable {
    case card, grant, datovka, root
}

/// A device key's kind (pai's `KEY_KINDS`): the iPhone's and the Watch's (Paigram), the Mac's (Vela).
public enum PaiKeyKind: String, Equatable, CaseIterable {
    case iphone, watch, mac

    /// How a card names the device.
    public var name: String {
        switch self {
        case .iphone: return "iPhone"
        case .watch: return "Apple Watch"
        case .mac: return "Mac"
        }
    }
}

/// `POST /changes/<hash>/tap`: the row's nonce (`card`) or a fresh holder nonce (`grant`, `datovka`), `issuedAt` (epoch
/// seconds, `root`), and when this tap lapses (ms).
public struct PaiTap: Decodable, Equatable {
    public let nonce: String?
    public let issuedAt: Int64?
    public let expires: Double

    public init(nonce: String?, issuedAt: Int64?, expires: Double) {
        self.nonce = nonce
        self.issuedAt = issuedAt
        self.expires = expires
    }
}

/// A card's routes on the box, for a hash `PaiChangeCheck.isHash` took.
public enum PaiChangePath {
    /// Allow the holder to finish its bounded checks on both devices. These are HTTP ceilings only.
    /// The server still enforces the card expiry, the two-minute tap and single use.
    public static let tapTimeout: TimeInterval = 145
    public static let approveTimeout: TimeInterval = 115

    public static func card(_ hash: String) -> String { "/changes/\(hash)" }
    public static func tap(_ hash: String) -> String { "/changes/\(hash)/tap" }
    public static func approve(_ hash: String) -> String { "/changes/\(hash)/approve" }
    public static func deny(_ hash: String) -> String { "/changes/\(hash)/deny" }
    public static func script(_ hash: String) -> String { "/changes/\(hash)/script" }
    public static func datovkaFile(_ hash: String, sha256: String) -> String { "/changes/\(hash)/datovka/\(sha256)" }
}

/// The box's refusal codes on the key and card routes (400 `{error, code}`).
public enum PaiSignCode: String {
    case noKey = "no-key", notPinned = "not-pinned", holder, notPending = "not-pending", lapsed, forged
    case badAssertion = "bad-assertion", badRequest = "bad-request", badKey = "bad-key", badProof = "bad-proof"
    case alreadyPaired = "already-paired", staleSignIn = "stale-sign-in", ticketGone = "ticket-gone", nothingPinned = "nothing-pinned"

    /// His words for the code; the box's own message where it already says why.
    public func words(box message: String) -> String {
        switch self {
        case .noKey: return "This device holds no paired key: pair it in Paigram › Settings › pai."
        case .notPinned: return "This device does not approve this card: a new device approves once your iPhone confirms it; an Apple Watch or Mac approves only agents' cards and browser tasks."
        case .holder: return "The secrets holder did not answer: try again."
        case .lapsed: return "That took too long: tap Approve again."
        case .forged: return "This card fails pai's seals: do not approve it."
        case .badAssertion: return "pai refused the signature."
        case .alreadyPaired: return "This key is paired already."
        case .staleSignIn: return "Sign in again: pairing an iPhone takes a sign-in from the last 5 minutes."
        case .ticketGone: return "The sign-in expired or was used: pair again."
        case .nothingPinned: return "No other iPhone approves yet, so none can confirm this one."
        case .notPending, .badRequest, .badKey, .badProof: return message
        }
    }
}

// MARK: - Canonical JSON

/// JSON as pai hashes it (`protocol/change.ts` `canonical`, holder.py's and root's the same): object keys sorted by
/// UTF-16 code unit at every depth, no whitespace, strings as `JSON.stringify` writes them, integers in decimal. A
/// record holds only strings, safe integers, booleans, null, arrays and objects: decoding refuses anything else (a
/// float, an integer past 2^53 − 1, a lone surrogate, which no Swift string can hold), so the card is refused.
public enum PaiCanonical {
    public static let maxSafeInteger: Int64 = 9_007_199_254_740_991

    public indirect enum Value: Codable, Equatable {
        case string(String), int(Int64), bool(Bool), null
        case array([Value]), object([String: Value])

        public init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if c.decodeNil() {
                self = .null
            } else if let v = try? c.decode(Bool.self) {
                self = .bool(v)
            } else if let v = try? c.decode(Int64.self) {
                guard (-maxSafeInteger...maxSafeInteger).contains(v) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "an integer past 2^53 - 1") }
                self = .int(v)
            } else if let v = try? c.decode(String.self) {
                self = .string(v)
            } else if let v = try? c.decode([Value].self) {
                self = .array(v)
            } else if let v = try? c.decode([String: Value].self) {
                self = .object(v)
            } else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a string, safe integer, boolean, null, array or object")
            }
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case let .string(v): try c.encode(v)
            case let .int(v): try c.encode(v)
            case let .bool(v): try c.encode(v)
            case .null: try c.encodeNil()
            case let .array(v): try c.encode(v)
            case let .object(v): try c.encode(v)
            }
        }

        public subscript(key: String) -> Value? { object?[key] }
        public var string: String? { if case let .string(v) = self { return v }; return nil }
        public var int: Int64? { if case let .int(v) = self { return v }; return nil }
        public var array: [Value]? { if case let .array(v) = self { return v }; return nil }
        public var object: [String: Value]? { if case let .object(v) = self { return v }; return nil }
    }

    public static func encode(_ value: Value) -> Data {
        var out = ""
        write(value, into: &out)
        return Data(out.utf8)
    }

    private static func write(_ value: Value, into out: inout String) {
        switch value {
        case let .string(v): writeString(v, into: &out)
        case let .int(v): out += String(v)
        case let .bool(v): out += v ? "true" : "false"
        case .null: out += "null"
        case let .array(items):
            out += "["
            for (index, item) in items.enumerated() {
                if index > 0 { out += "," }
                write(item, into: &out)
            }
            out += "]"
        case let .object(fields):
            out += "{"
            for (index, key) in fields.keys.sorted(by: { $0.utf16.lexicographicallyPrecedes($1.utf16) }).enumerated() {
                if index > 0 { out += "," }
                writeString(key, into: &out)
                out += ":"
                write(fields[key]!, into: &out)
            }
            out += "}"
        }
    }

    /// `JSON.stringify`'s escapes: `"` and `\`, the five short ones, every other control below U+0020 as `\u00xx`.
    private static func writeString(_ text: String, into out: inout String) {
        out += "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }
}

// MARK: - What the screen shows

/// One line of a card's screen: what, and its value as it is in the record, escaped; `flagged` when he should look twice
/// (a site's international name).
public struct PaiBindingLine: Equatable {
    public let label: String
    public let value: String
    public let flagged: Bool

    init(label: String, value: String, flagged: Bool = false) {
        self.label = label
        self.value = value
        self.flagged = flagged
    }
}

/// A card's screen, built from its record: a headline (the Face ID reason's), its lines (pai's docs/device-keys.md,
/// "The screen shows") and a text quoted whole apart from them (a grant's task), its lines escaped one by one.
public struct PaiBinding: Equatable {
    public let headline: String
    public let lines: [PaiBindingLine]
    public let quote: String?

    init(headline: String, lines: [PaiBindingLine], quote: String? = nil) {
        self.headline = headline
        self.lines = lines
        self.quote = quote
    }
}

public enum PaiChangeFormat {
    /// Control characters, bidi overrides and isolates (U+202A to U+202E, U+2066 to U+2069) and newlines as escapes, so
    /// no value hides or reorders what is around it.
    public static func escaped(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if hidden(scalar) {
                    out += "\\u{\(String(scalar.value, radix: 16, uppercase: true))}"
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }

    private static func hidden(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control || (0x202A...0x202E).contains(scalar.value) || (0x2066...0x2069).contains(scalar.value)
            || scalar.value == 0x2028 || scalar.value == 0x2029
    }

    /// A value as the screen shows it: a string as is, anything else as its canonical JSON; escaped.
    public static func text(_ value: PaiCanonical.Value?) -> String {
        guard let value else { return "–" }
        return escaped(value.string ?? String(decoding: PaiCanonical.encode(value), as: UTF8.self))
    }

    /// The Face ID reason: what is approved, from the record.
    public static func reason(_ binding: PaiBinding) -> String {
        let headline = binding.headline.count > 100 ? String(binding.headline.prefix(99)) + "…" : binding.headline
        return "Approve: \(headline)"
    }

    /// The card screen's title as the box words the card, when it is one short line: the record's reason for pai's own
    /// cards; for the device-pins card the reason up to its first ": " ("Confirm new Apple Watch: add …", else "Confirm
    /// devices"); a grant's kind ("Browser task", "Extend browser task"); nil for every other card (the screen says
    /// "Approve").
    public static func title(kind: PaiSignKind, record: PaiCanonical.Value) -> String? {
        if kind == .grant { return PaiGrantFormat.title(record) }
        let pins = kind == .root && record["args"]?["name"]?.string == PaiPins.name
        guard pins || (kind == .card && PaiChangeCheck.paiOp(record) != nil) else { return nil }
        let reason = record["reason"]?.string ?? ""
        let head = (pins ? reason.components(separatedBy: ": ").first ?? "" : reason).trimmingCharacters(in: .whitespaces)
        if !head.isEmpty, head.count <= titleLimit { return escaped(head) }
        return pins ? "Confirm devices" : nil
    }

    /// The longest reason a title takes whole.
    static let titleLimit = 60

    public static func binding(kind: PaiSignKind, record: PaiCanonical.Value) -> PaiBinding {
        let args = record["args"]
        let arg = { (key: String) in text(args?[key]) }
        let reason = PaiBindingLine(label: "Why", value: text(record["reason"]))
        switch kind {
        case .grant:
            return PaiGrantFormat.binding(record)
        case .root:
            let sha = args?["sha256"]?.string.map { escaped(String($0.prefix(16))) } ?? "–"
            if args?["name"]?.string == PaiPins.name {
                return PaiBinding(headline: title(kind: kind, record: record) ?? PaiPins.name, lines: [
                    PaiBindingLine(label: "Script", value: arg("name")),
                    PaiBindingLine(label: "sha256", value: sha),
                ])
            }
            return PaiBinding(headline: "Run “\(arg("name"))” as root on the box", lines: [
                PaiBindingLine(label: "Script", value: arg("name")),
                PaiBindingLine(label: "sha256", value: sha),
                reason,
            ])
        case .datovka:
            let recipient = [arg("box_id"), args?["box_name"].map { text($0) }].compactMap { $0 }.joined(separator: " · ")
            let files = (args?["files"]?.array ?? []).map { file in
                let size = file["bytes"]?.int.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "–"
                let sha = file["sha256"]?.string.map { escaped(String($0.prefix(8))) } ?? "–"
                return PaiBindingLine(label: "File", value: "\(text(file["name"])) · \(size) · \(sha)")
            }
            return PaiBinding(headline: "Send “\(arg("subject"))” to \(recipient)", lines: [
                PaiBindingLine(label: "From box", value: arg("box")),
                PaiBindingLine(label: "To", value: recipient),
                PaiBindingLine(label: "Subject", value: arg("subject")),
            ] + files + [reason])
        case .card:
            return paiCard(record, args: args, arg: arg) ?? PaiBinding(
                headline: "\(text(record["connector"])) \(text(record["op"]))",
                lines: [PaiBindingLine(label: "Connector", value: text(record["connector"])), PaiBindingLine(label: "Op", value: text(record["op"]))]
                    + (args?.object ?? [:]).keys.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }.map { PaiBindingLine(label: escaped($0), value: arg($0)) }
                    + [reason]
            )
        }
    }

    /// pai's own cards (`pai:unlock`, `pai:sensitive`).
    private static func paiCard(_ record: PaiCanonical.Value, args: PaiCanonical.Value?, arg: (String) -> String) -> PaiBinding? {
        switch PaiChangeCheck.paiOp(record) {
        case "unlock":
            let machines = (args?["machines"]?.array ?? []).map { text($0) }.joined(separator: " and ")
            return PaiBinding(headline: "Unlock commands for \(arg("minutes")) min on \(machines)", lines: [
                PaiBindingLine(label: "Minutes", value: arg("minutes")),
                PaiBindingLine(label: "Machines", value: machines),
            ])
        case "sensitive":
            let add = args?["action"]?.string == "add"
            return PaiBinding(headline: "\(add ? "Add" : "Remove") \(arg("kind")) \(arg("value")) \(add ? "to" : "from") the sensitive list", lines: [
                PaiBindingLine(label: "Action", value: arg("action")),
                PaiBindingLine(label: "Kind", value: arg("kind")),
                PaiBindingLine(label: "Value", value: arg("value")),
            ])
        default:
            return nil
        }
    }
}

// MARK: - The pin script

/// `device-pins`, the root script pai generates to pin the paired keys (`protocol/device-pins.ts` `pinScript`): every
/// kind in the secrets holder, the iPhone keys in root and the kill switch; a fixed template and one key block. The
/// device checks that the script less its block's lines is pai's template (`templateSHA256`, the literal pai's test
/// holds too) and shows each key of the block with its kind, so a card never pins a key he did not see.
public enum PaiPins {
    public static let name = "device-pins"
    /// sha256 of the template: `pinScript` of any keys, less the key lines (pai's `PIN_TEMPLATE_SHA256`).
    public static let templateSHA256 = "2414b10895109164de138caa025935e7224581a7369618a82b9539a2984a1659"

    static let blockStart = "KEYS=$(/usr/bin/cat <<'DEVICE_KEYS'"
    static let blockEnd = "DEVICE_KEYS"

    /// One line of the block: `<id> <iphone|watch|mac> <SPKI DER, standard base64> <createdAt ms>`.
    public struct Key: Equatable {
        public let id: String
        public let kind: PaiKeyKind
        public let spki: Data
        public let createdAt: Int64
    }

    /// The keys a device-pins script pins; nil unless the rest of it is pai's template, every line is one key and one is
    /// an iPhone's.
    public static func keys(in script: Data) -> [Key]? {
        guard let (template, keys) = split(script), keys.contains(where: { $0.kind == .iphone }),
              PaiChangeCheck.hex(SHA256.hash(data: template)) == templateSHA256 else { return nil }
        return keys
    }

    /// The script less its block's lines, and the block's keys; nil when it is not ASCII, has no single block, or a line
    /// is not a key whose id is its own.
    static func split(_ script: Data) -> (template: Data, keys: [Key])? {
        guard script.allSatisfy({ $0 < 0x80 }) else { return nil }
        let lines = String(decoding: script, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.filter({ $0 == blockStart }).count == 1, let start = lines.firstIndex(of: blockStart),
              let end = lines[(start + 1)...].firstIndex(of: blockEnd) else { return nil }
        var keys: [Key] = []
        for line in lines[(start + 1)..<end] {
            let fields = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 4, let kind = PaiKeyKind(rawValue: fields[1]), let spki = Data(base64Encoded: fields[2]), PaiDeviceKey.isKey(spki: spki),
                  PaiDeviceKey.keyId(spki: spki) == fields[0], let createdAt = Int64(fields[3]), createdAt > 0 else { return nil }
            keys.append(Key(id: fields[0], kind: kind, spki: spki, createdAt: createdAt))
        }
        let template = (lines[...start] + lines[end...]).joined(separator: "\n")
        return (Data(template.utf8), keys)
    }
}

import CryptoKit
import Foundation

/// What a device checks and shows before Face ID signs a change card (pai's docs/device-keys.md, "What the device checks
/// before Face ID"), the same on the iPhone and the Watch: the card's record hashes to the card, the kind comes from the
/// record (`signKind`), the challenge is rebuilt here from the record and the tap, and the screen's lines are built from
/// the record alone (`PaiChangeFormat`), never from the box's words about it.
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

    /// The first checks: the card is the one asked for, its record hashes to it, it is pending and its kind is known.
    public static func check(requested: String, hash: String, status: String, record: PaiCanonical.Value?) throws -> PaiSignKind {
        guard isHash(requested), hash == requested else { throw Failure.wrongChange }
        guard let record, hashOf(record) == hash else { throw Failure.forged }
        guard status == "pending" else { throw Failure.notPending(status) }
        guard let kind = signKind(record) else { throw Failure.unknownKind }
        return kind
    }

    /// The verifier a record goes to, from the record alone: a browser step (`v: 2`), root's `apply`, a datovka send, or
    /// any other op (pai verifies it). nil for anything else: refused.
    public static func signKind(_ record: PaiCanonical.Value) -> PaiSignKind? {
        if record["v"] == .int(2) { return .browser }
        guard record["kind"] == .string("op"), let connector = record["connector"]?.string, let op = record["op"]?.string else { return nil }
        switch (connector, op) {
        case ("pai-root", "apply"): return .root
        case ("secrets", "datovka_send"): return .datovka
        default: return .card
        }
    }

    /// pai's own card for op `op` (`pai:<op>`): its op, else nil.
    public static func paiOp(_ record: PaiCanonical.Value) -> String? {
        record["kind"] == .string("op") && record["connector"] == .string("pai") ? record["op"]?.string : nil
    }

    /// The Watch signs only kind `card`, and never a `pai:key` card (a Watch key is paired by a pinned iPhone key).
    public static func watchSigns(_ record: PaiCanonical.Value) -> Bool {
        signKind(record) == .card && paiOp(record) != "key"
    }

    /// The 32 bytes the assertion signs, rebuilt from the record and the tap.
    public static func challenge(kind: PaiSignKind, hash: String, record: PaiCanonical.Value, tap: PaiTap, now: Date = Date()) throws -> Data {
        switch kind {
        case .browser:
            guard let bytes = hashBytes(hash) else { throw Failure.wrongChange }
            return bytes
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

    /// A hash's 32 bytes.
    static func hashBytes(_ hash: String) -> Data? {
        guard isHash(hash) else { return nil }
        var bytes = Data(capacity: 32)
        var index = hash.startIndex
        while index < hash.endIndex {
            let next = hash.index(index, offsetBy: 2)
            bytes.append(UInt8(hash[index..<next], radix: 16)!)
            index = next
        }
        return bytes
    }

    public static func hex<D: Sequence>(_ bytes: D) -> String where D.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// Who verifies a card's signature, decided by its record (`PaiChangeCheck.signKind`).
public enum PaiSignKind: String, Equatable {
    case card, browser, datovka, root
}

/// `POST /changes/<hash>/tap`: the row's nonce (`card`) or a fresh holder nonce (`datovka`), `issuedAt` (epoch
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
    public static func card(_ hash: String) -> String { "/changes/\(hash)" }
    public static func tap(_ hash: String) -> String { "/changes/\(hash)/tap" }
    public static func approve(_ hash: String) -> String { "/changes/\(hash)/approve" }
    public static func deny(_ hash: String) -> String { "/changes/\(hash)/deny" }
    public static func screenshot(_ hash: String) -> String { "/changes/\(hash).png" }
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
        case .notPinned: return "This device does not approve this card: a new iPhone approves once your other iPhone confirms it, an Apple Watch only pai's own checks."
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

/// One line of a card's screen: what, and its value as it is in the record, escaped.
public struct PaiBindingLine: Equatable {
    public let label: String
    public let value: String
}

/// A card's screen, built from its record: a headline (the Face ID reason's) and its lines (pai's docs/device-keys.md,
/// "The screen shows").
public struct PaiBinding: Equatable {
    public let headline: String
    public let lines: [PaiBindingLine]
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
    /// cards; for the device-pins card the reason up to its first ": " ("Confirm new iPhone: add …", else "Confirm
    /// iPhones"); nil for every other card (the screen says "Approve").
    public static func title(kind: PaiSignKind, record: PaiCanonical.Value) -> String? {
        let pins = kind == .root && record["args"]?["name"]?.string == PaiPins.name
        guard pins || (kind == .card && PaiChangeCheck.paiOp(record) != nil) else { return nil }
        let reason = record["reason"]?.string ?? ""
        let head = (pins ? reason.components(separatedBy: ": ").first ?? "" : reason).trimmingCharacters(in: .whitespaces)
        if !head.isEmpty, head.count <= titleLimit { return escaped(head) }
        return pins ? "Confirm iPhones" : nil
    }

    /// The longest reason a title takes whole.
    static let titleLimit = 60

    public static func binding(kind: PaiSignKind, record: PaiCanonical.Value) -> PaiBinding {
        let args = record["args"]
        let arg = { (key: String) in text(args?[key]) }
        let reason = PaiBindingLine(label: "Why", value: text(record["reason"]))
        switch kind {
        case .browser:
            let vault = record["vault"]?["kind"].map { [PaiBindingLine(label: "Vault", value: text($0))] } ?? []
            return PaiBinding(headline: "\(text(record["action"])) on \(text(record["origin"]))", lines: [
                PaiBindingLine(label: "Where", value: text(record["origin"]) + text(record["path"])),
                PaiBindingLine(label: "Action", value: text(record["action"])),
                PaiBindingLine(label: "Summary", value: text(record["summary"])),
            ] + vault)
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

    /// A standing grant's last day, as pai words it: the UTC date.
    private static let utcDay: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return formatter
    }()

    /// pai's own cards (`pai:unlock`, `pai:standing`, `pai:sensitive`, `pai:key`).
    private static func paiCard(_ record: PaiCanonical.Value, args: PaiCanonical.Value?, arg: (String) -> String) -> PaiBinding? {
        switch PaiChangeCheck.paiOp(record) {
        case "unlock":
            let machines = (args?["machines"]?.array ?? []).map { text($0) }.joined(separator: " and ")
            return PaiBinding(headline: "Unlock commands for \(arg("minutes")) min on \(machines)", lines: [
                PaiBindingLine(label: "Minutes", value: arg("minutes")),
                PaiBindingLine(label: "Machines", value: machines),
            ])
        case "standing":
            let until = args?["expires_at"]?.int.map { utcDay.string(from: Date(timeIntervalSince1970: Double($0) / 1000)) } ?? "–"
            return PaiBinding(headline: "Always approve “\(arg("class"))” on \(arg("host"))\(arg("path")) for \(arg("agent"))", lines: [
                PaiBindingLine(label: "Agent", value: arg("agent")),
                PaiBindingLine(label: "Where", value: arg("host") + arg("path")),
                PaiBindingLine(label: "Step class", value: arg("class")),
                PaiBindingLine(label: "Selectors", value: arg("selectors")),
                PaiBindingLine(label: "Cap per day", value: arg("cap")),
                PaiBindingLine(label: "Until", value: until),
            ])
        case "sensitive":
            let add = args?["action"]?.string == "add"
            return PaiBinding(headline: "\(add ? "Add" : "Remove") \(arg("kind")) \(arg("value")) \(add ? "to" : "from") the sensitive list", lines: [
                PaiBindingLine(label: "Action", value: arg("action")),
                PaiBindingLine(label: "Kind", value: arg("kind")),
                PaiBindingLine(label: "Value", value: arg("value")),
            ])
        case "key":
            let spki = args?["publicKey"]?.string.flatMap(Base64URL.decode).flatMap { PaiDeviceKey.isKey(spki: $0) ? $0 : nil }
            return PaiBinding(headline: "Pair an Apple Watch", lines: [
                PaiBindingLine(label: "Pair", value: "Apple Watch"),
                PaiBindingLine(label: "Fingerprint", value: spki.map { PaiDeviceKey.fingerprint(spki: $0) } ?? "not a P-256 key"),
            ])
        default:
            return nil
        }
    }
}

// MARK: - The pin script

/// `device-pins`, the root script pai generates to pin the paired iPhone keys in root, the secrets holder and the kill
/// switch (`protocol/device-pins.ts` `pinScript`): a fixed template and one key block. The device checks that the script
/// less its block's lines is pai's template (`templateSHA256`, the literal pai's test holds too) and shows each key of
/// the block, so a card never pins a key he did not see.
public enum PaiPins {
    public static let name = "device-pins"
    /// sha256 of the template: `pinScript` of any keys, less the key lines (pai's `PIN_TEMPLATE_SHA256`).
    public static let templateSHA256 = "e286651b1163fa4a0721b0559f4f7cffac8aefbc6add19986df9b60bf5d35894"

    static let blockStart = "KEYS=$(/usr/bin/cat <<'DEVICE_KEYS'"
    static let blockEnd = "DEVICE_KEYS"

    /// One line of the block: `<id> <SPKI DER, standard base64> <createdAt ms>`.
    public struct Key: Equatable {
        public let id: String
        public let spki: Data
        public let createdAt: Int64
    }

    /// The keys a device-pins script pins; nil unless the rest of it is pai's template and every line is one key.
    public static func keys(in script: Data) -> [Key]? {
        guard let (template, keys) = split(script), !keys.isEmpty,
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
            guard fields.count == 3, let spki = Data(base64Encoded: fields[1]), PaiDeviceKey.isKey(spki: spki),
                  PaiDeviceKey.keyId(spki: spki) == fields[0], let createdAt = Int64(fields[2]), createdAt > 0 else { return nil }
            keys.append(Key(id: fields[0], spki: spki, createdAt: createdAt))
        }
        let template = (lines[...start] + lines[end...]).joined(separator: "\n")
        return (Data(template.utf8), keys)
    }
}

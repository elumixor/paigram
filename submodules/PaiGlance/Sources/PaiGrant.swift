import CryptoKit
import Foundation

/// A browser task's grant (pai's `protocol/grant.ts`, docs/browser.md "The task grant"): his one tap per task,
/// the op record `browser:task` whose args with its agent are the grant the secrets holder keeps. Before Face ID this
/// device refuses a grant pai or the holder would refuse (`problem`, every check of pai's `grantProblem` and
/// `taskProblem`, the same refusals), and signs the holder's own challenge over it (`challenge`, pai's `grantChallenge`).
public enum PaiGrant {
    public static let connector = "browser"
    public static let op = "task"

    static let limits = (sites: 8, vault: 6, on: 8, agent: 64, name: 200, detail: 300)
    static let taskLimits = (chars: 2000, lines: 30)
    public static let minutes: ClosedRange<Int64> = 5...720

    public static let vaultKinds = ["login", "card", "create_login"]
    private static let grantKeys: Set<String> = ["adds", "agent", "cap", "extends", "grant", "minutes", "sites", "spent", "task", "vault"]
    private static let addsKeys: Set<String> = ["cap", "minutes", "sites", "task", "vault"]
    private static let entryKeys: [String: Set<String>] = [
        "login": ["detail", "item", "kind", "name"],
        "card": ["detail", "item", "kind", "name", "on"],
        "create_login": ["detail", "item", "kind", "name"],
    ]
    private static let challengeTag = "pai-grant"
    /// The op the challenge names: no other kind's bytes carry it.
    private static let challengeOp = "browser_task"
    private static let hostMax = 253
    private static let httpsPort = 443
    private static let portMax = 65535
    /// JavaScript's `\s`: what pai's "the task is empty" sees through.
    private static let jsSpaces: [ClosedRange<UInt32>] = [0x09...0x0D, 0x20...0x20, 0xA0...0xA0, 0x1680...0x1680, 0x2000...0x200A, 0x2028...0x2029, 0x202F...0x202F, 0x205F...0x205F, 0x3000...0x3000, 0xFEFF...0xFEFF]

    private typealias Value = PaiCanonical.Value

    /// The grant a `browser:task` record carries: its args and its agent; nil when its args are no object.
    public static func of(_ record: PaiCanonical.Value) -> PaiCanonical.Value? {
        guard var fields = record["args"]?.object else { return nil }
        fields["agent"] = record["agent"]
        return .object(fields)
    }

    /// The holder's challenge: sha256 of `pai-grant\n` + the canonical grant with the tap's holder nonce and its op.
    public static func challenge(record: PaiCanonical.Value, nonce: String) throws -> Data {
        guard record["connector"] == .string(connector), record["op"] == .string(op), !nonce.isEmpty, case var .object(fields)? = of(record) else {
            throw PaiChangeCheck.Failure.malformed("a grant signs a browser task's record and the holder's nonce")
        }
        let why = problem(.object(fields))
        guard why.isEmpty else { throw PaiChangeCheck.Failure.malformed(why) }
        fields["nonce"] = .string(nonce)
        fields["op"] = .string(challengeOp)
        return Data(SHA256.hash(data: Data("\(challengeTag)\n".utf8) + PaiCanonical.encode(.object(fields))))
    }

    // MARK: The checks

    /// "" when `grant` is a well-formed grant; else why not, in pai's words.
    public static func problem(_ grant: PaiCanonical.Value) -> String {
        guard let g = grant.object else { return "a grant is an object" }
        let extra = strangers(g, grantKeys)
        if !extra.isEmpty { return "a grant holds no \(extra.joined(separator: ", "))" }
        guard isText(g["agent"], max: limits.agent) else { return "agent is text of 1 to \(limits.agent) characters with no control characters" }
        guard let id = g["grant"]?.string, isUUID(id) else { return "grant is a lowercase uuid" }
        guard let text = g["task"]?.string else { return "the task is text" }
        let task = taskProblem(text)
        if !task.isEmpty { return task }
        guard let sites = strings(g["sites"]), (1...limits.sites).contains(sites.count), sites.allSatisfy(isHostname), ascending(sites) else {
            return "sites are 1 to \(limits.sites) lowercase hostnames of 2 labels or more, sorted, each once"
        }
        let cap = capProblem(g["cap"])
        if !cap.isEmpty { return cap }
        let vault = vaultProblem(g["vault"], sites: sites, cap: g["cap"])
        if !vault.isEmpty { return vault }
        guard isCount(g["spent"]) else { return "spent is minor units, a safe integer from 0" }
        guard let minutes = g["minutes"]?.int, Self.minutes.contains(minutes) else { return "minutes are \(Self.minutes.lowerBound) to \(Self.minutes.upperBound)" }
        guard (g["extends"] == nil) == (g["adds"] == nil) else { return "an Extend carries extends and adds, a first grant neither" }
        guard let head = g["extends"] else { return "" }
        guard let head = head.string, isUUID(head), head != id else { return "extends is the head grant's uuid" }
        return addsProblem(g["adds"], grant: g)
    }

    /// "" when `text` is a task text every party takes; else why not.
    public static func taskProblem(_ text: String) -> String {
        let scalars = text.unicodeScalars
        if scalars.allSatisfy({ scalar in jsSpaces.contains { $0.contains(scalar.value) } }) { return "the task is empty" }
        if scalars.count > taskLimits.chars { return "the task is longer than \(taskLimits.chars) characters" }
        if scalars.filter({ $0 == "\n" }).count + 1 > taskLimits.lines { return "the task has more than \(taskLimits.lines) lines" }
        if scalars.contains(where: { $0 != "\n" && isControl($0) }) { return "the task holds a control or format character other than a newline" }
        // A line feed is a character of its own (no grapheme joins it), so this finds every run of three.
        if text.contains("\n\n\n") { return "the task holds a run of blank lines" }
        return ""
    }

    /// A lowercase hostname of 2 labels or more, its last not all digits (no IPv4 address).
    public static func isHostname(_ host: String) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        return host.utf8.count <= hostMax && labels.count >= 2 && labels.allSatisfy(isLabel) && !(labels.last?.utf8.allSatisfy(isDigit) ?? true)
    }

    private static func capProblem(_ cap: Value?) -> String {
        if cap == .null { return "" }
        guard let c = cap?.object, strangers(c, ["amount", "currency"]).isEmpty, let amount = c["amount"]?.int, amount > 0,
              let currency = c["currency"]?.string, currency.utf8.count == 3, currency.utf8.allSatisfy({ (0x41...0x5A).contains($0) }) else {
            return "cap is null or {amount, currency}: minor units more than 0, 3 capital letters"
        }
        return ""
    }

    private static func vaultProblem(_ vault: Value?, sites: [String], cap: Value?) -> String {
        guard let entries = vault?.array, entries.count <= limits.vault else { return "vault is a list of at most \(limits.vault) entries" }
        if let problem = entries.lazy.map({ entryProblem($0, sites: sites) }).first(where: { !$0.isEmpty }) { return problem }
        let keys = entries.map { [$0["kind"]?.string ?? "", $0["item"]?.string ?? ""] }
        guard zip(keys, keys.dropFirst()).allSatisfy({ precedes($0[0], $1[0]) || ($0[0] == $1[0] && precedes($0[1], $1[1])) }) else {
            return "vault is sorted by kind then item, each once"
        }
        return cap == .null && entries.contains(where: { $0["kind"] == .string("card") }) ? "a card needs a cap" : ""
    }

    private static func entryProblem(_ entry: Value, sites: [String]) -> String {
        guard let e = entry.object, let kind = e["kind"]?.string, let keys = entryKeys[kind] else {
            return "each vault entry's kind is one of \(vaultKinds.joined(separator: ", "))"
        }
        if !strangers(e, keys).isEmpty { return "a \(kind) entry holds only \(keys.sorted().joined(separator: ", "))" }
        guard isText(e["name"], max: limits.name), isText(e["detail"], max: limits.detail) else {
            return "a \(kind) entry's name and detail are text with no control characters"
        }
        if kind == "create_login" {
            return e["item"] == .string("") && isOrigin(e["detail"], on: sites) ? "" : "a create_login entry's item is \"\" and its detail an exact https origin on a site"
        }
        guard let item = e["item"]?.string, (1...64).contains(item.utf8.count), item.utf8.allSatisfy({ (0x21...0x7E).contains($0) }) else {
            return "a \(kind) entry's item is a vault id"
        }
        if kind == "login" { return "" }
        guard let on = strings(e["on"]), (1...limits.on).contains(on.count), on.allSatisfy({ isOrigin(.string($0), on: sites) }), ascending(on) else {
            return "a card's on is 1 to \(limits.on) exact https origins on its sites, sorted, each once"
        }
        return ""
    }

    private static func addsProblem(_ adds: Value?, grant g: [String: Value]) -> String {
        guard let a = adds?.object, strangers(a, addsKeys).isEmpty else { return "adds holds only \(addsKeys.sorted().joined(separator: ", "))" }
        let sites = strings(g["sites"]) ?? []
        guard let added = strings(a["sites"]), added.allSatisfy(sites.contains), ascending(added) else { return "adds.sites are some of the grant's sites, in order" }
        let own = (g["vault"]?.array ?? []).map(PaiCanonical.encode)
        let at = a["vault"]?.array.map { $0.map { own.firstIndex(of: PaiCanonical.encode($0)) ?? -1 } } ?? [-1]
        guard at.allSatisfy({ $0 >= 0 }), zip(at, at.dropFirst()).allSatisfy({ $0 < $1 }) else { return "adds.vault are some of the grant's vault entries, in order" }
        if let cap = a["cap"], cap != g["cap"]?["amount"] { return "adds.cap is the grant's cap" }
        if let minutes = a["minutes"], minutes != g["minutes"] { return "adds.minutes are the grant's minutes" }
        return a["task"] == nil || a["task"] == .bool(true) ? "" : "adds.task is true when the text changed, else absent"
    }

    // MARK: Pieces

    /// Whether `value` is an exact https origin (`https://host[:port]`, never :443) on one of `sites` or under it.
    private static func isOrigin(_ value: Value?, on sites: [String]) -> Bool {
        guard let text = value?.string, text.hasPrefix("https://") else { return false }
        let rest = text.dropFirst("https://".count)
        let host = String(rest.prefix { $0 != ":" })
        let port = rest.dropFirst(host.count)
        if !port.isEmpty {
            let digits = port.dropFirst().utf8
            guard port.first == ":", (1...5).contains(digits.count), digits.first != UInt8(ascii: "0"), digits.allSatisfy(isDigit),
                  let number = Int(String(port.dropFirst())), number <= portMax, number != httpsPort else { return false }
        }
        return isHostname(host) && sites.contains { host == $0 || host.hasSuffix(".\($0)") }
    }

    /// `[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?`
    private static func isLabel(_ label: Substring) -> Bool {
        let bytes = Array(label.utf8)
        let inner = { (b: UInt8) in isDigit(b) || (0x61...0x7A).contains(b) }
        guard let first = bytes.first, let last = bytes.last, bytes.count <= 63, inner(first), inner(last) else { return false }
        return bytes.allSatisfy { inner($0) || $0 == UInt8(ascii: "-") }
    }

    private static func isDigit(_ byte: UInt8) -> Bool { (0x30...0x39).contains(byte) }

    private static func isUUID(_ text: String) -> Bool {
        let groups = text.split(separator: "-", omittingEmptySubsequences: false)
        return groups.map(\.utf8.count) == [8, 4, 4, 4, 12] && groups.allSatisfy { $0.utf8.allSatisfy { isDigit($0) || (0x61...0x66).contains($0) } }
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        [.control, .format].contains(scalar.properties.generalCategory)
    }

    /// Text of 1 to `max` code points with no control or format character.
    private static func isText(_ value: Value?, max: Int) -> Bool {
        guard let text = value?.string else { return false }
        return (1...max).contains(text.unicodeScalars.count) && !text.unicodeScalars.contains(where: isControl)
    }

    private static func isCount(_ value: Value?) -> Bool { (value?.int ?? -1) >= 0 }

    /// A list of strings only; nil for anything else.
    private static func strings(_ value: Value?) -> [String]? {
        guard let items = value?.array else { return nil }
        let texts = items.compactMap(\.string)
        return texts.count == items.count ? texts : nil
    }

    /// The keys of `fields` outside `keys`, sorted.
    private static func strangers(_ fields: [String: Value], _ keys: Set<String>) -> [String] {
        fields.keys.filter { !keys.contains($0) }.sorted(by: precedes)
    }

    /// JavaScript's `<` on strings: UTF-16 code units.
    static func precedes(_ a: String, _ b: String) -> Bool { a.utf16.lexicographicallyPrecedes(b.utf16) }

    private static func ascending(_ texts: [String]) -> Bool { zip(texts, texts.dropFirst()).allSatisfy(precedes) }
}

import Foundation

/// A grant card in his words, from its record alone (docs/browser.md "What the device checks and shows"), the
/// same words as the web's `grant-view.ts`: the task quoted as he signs it, each site (an international name shown in
/// its Unicode form and flagged, mixed scripts the louder), each vault entry (a card with the pages it is typed on), the
/// cap or that there is none, how long it holds after his tap, and on an Extend what it adds, what was spent and that it
/// replaces the grant in force. Every value escaped (`PaiChangeFormat.escaped`).
public enum PaiGrantFormat {
    private typealias Value = PaiCanonical.Value

    private static let hour: Int64 = 60
    private static let vaultWord = ["login": "Login", "card": "Card", "create_login": "New login"]

    public static func binding(_ record: PaiCanonical.Value) -> PaiBinding {
        let g = PaiGrant.of(record) ?? .object([:])
        let task = (g["task"]?.string ?? "").components(separatedBy: "\n")
        let extends = g["extends"] != nil
        let vault = (g["vault"]?.array ?? []).map(entry)
        var lines: [PaiBindingLine] = []
        if extends {
            let added = adds(g)
            lines.append(line("Adds", added.isEmpty ? "nothing: it renews the time" : added))
        }
        lines += (g["sites"]?.array ?? []).map { site(PaiChangeFormat.text($0)) }
        lines += vault.isEmpty ? [line("Vault", "none")] : vault
        lines.append(line("Spending cap", cap(g).map { "\($0) (pai counts each payment the browser declares; the vault never sees amounts)" }
            ?? "none: no vault card; a card a site keeps is caught only by the check"))
        if let spent = g["spent"]?.int, spent > 0, let currency = g["cap"]?["currency"]?.string {
            lines.append(line("Spent", "\(amount(spent, currency)) so far"))
        }
        lines.append(line("For", "\(minutes(g["minutes"])) after you approve"))
        if extends { lines.append(line("Replaces", "the grant in force")) }
        lines.append(line("Why", PaiChangeFormat.text(record["reason"])))
        return PaiBinding(
            headline: PaiChangeFormat.escaped(task.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: " ")),
            lines: lines,
            quote: task.map(PaiChangeFormat.escaped).joined(separator: "\n")
        )
    }

    /// The card's one question: a first grant's sites and cap; an Extend's additions, or a renewal when it adds nothing.
    public static func question(_ record: PaiCanonical.Value) -> String {
        let g = PaiGrant.of(record) ?? .object([:])
        if g["extends"] != nil {
            let added = adds(g)
            return added.isEmpty ? "Renew the task for \(minutes(g["minutes"]))?" : "Extend the task with \(added)?"
        }
        let sites = (g["sites"]?.array ?? []).map { PaiChangeFormat.text($0) }.joined(separator: ", ")
        return "Approve the task on \(sites)\(cap(g).map { ", \($0)" } ?? "")?"
    }

    /// The screen's title.
    public static func title(_ record: PaiCanonical.Value) -> String {
        record["args"]?["extends"] == nil ? "Browser task" : "Extend browser task"
    }

    /// 45 "45 minutes", 60 "1 hour", 150 "2 h 30 min".
    public static func minutes(_ value: PaiCanonical.Value?) -> String {
        let total = value?.int ?? 0
        let (hours, rest) = (total / hour, total % hour)
        if hours == 0 { return "\(rest) minutes" }
        if rest != 0 { return "\(hours) h \(rest) min" }
        return hours == 1 ? "1 hour" : "\(hours) hours"
    }

    /// "up to €100.00"; nil with no cap.
    private static func cap(_ g: Value) -> String? {
        guard let amount = g["cap"]?["amount"]?.int, let currency = g["cap"]?["currency"]?.string else { return nil }
        return "up to \(Self.amount(amount, currency))"
    }

    /// What an Extend adds, in one line; "" for nothing.
    private static func adds(_ g: Value) -> String {
        guard let a = g["adds"] else { return "" }
        let currency = g["cap"]?["currency"]?.string
        return ((a["sites"]?.array ?? []).map { PaiChangeFormat.text($0) }
            + (a["vault"]?.array ?? []).map { PaiChangeFormat.text($0["name"]) }
            + [a["cap"]?.int.flatMap { cap in currency.map { "up to \(amount(cap, $0))" } }, a["minutes"].map { "for \(minutes($0))" },
               a["task"] == .bool(true) ? "the new task text" : nil].compactMap { $0 })
            .joined(separator: ", ")
    }

    /// One vault entry: its kind, then its name and detail; a card's pages after them.
    private static func entry(_ e: Value) -> PaiBindingLine {
        let kind = e["kind"]?.string ?? ""
        let pages = (e["on"]?.array ?? []).map { PaiChangeFormat.text($0).replacingOccurrences(of: "https://", with: "") }
        let typed = kind == "card" ? " · typed on \(pages.joined(separator: ", ")) (and its payment frames)" : ""
        return line(vaultWord[kind] ?? PaiChangeFormat.escaped(kind), "\(PaiChangeFormat.text(e["name"])) · \(PaiChangeFormat.text(e["detail"]))\(typed)")
    }

    /// A site as ASCII, an international one with its Unicode form beside it, flagged.
    private static func site(_ host: String) -> PaiBindingLine {
        guard let unicode = PaiIDN.unicode(host) else { return line("Site", host) }
        let why = PaiIDN.mixesScripts(unicode) ? "mixed scripts: it may pass for another name" : "an international name: check its letters"
        return PaiBindingLine(label: "Site", value: "\(host) · \(PaiChangeFormat.escaped(unicode)) · \(why)", flagged: true)
    }

    /// Minor units as he reads them; a currency outside ISO 4217 (which pai never writes) as its code.
    private static func amount(_ minor: Int64, _ currency: String) -> String {
        (try? PaiAmount.text(minor, currency: currency)) ?? "\(minor) minor units of \(PaiChangeFormat.escaped(currency))"
    }

    private static func line(_ label: String, _ value: String) -> PaiBindingLine {
        PaiBindingLine(label: label, value: value)
    }
}

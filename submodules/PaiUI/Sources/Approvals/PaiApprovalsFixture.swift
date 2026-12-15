import Foundation
import PaiGlance

/// Sample cards for the Approvals screen, one set per case of its design mock (typical, empty, many, long, loading,
/// offline, a refused approve, expired, Try again). Simulator only: `paigram://approvals?case=<name>` picks one; on a
/// device the screen always reads the box.
@available(iOS 16.0, *)
final class PaiApprovalsFixture {
    static let cases = ["typical", "empty", "many", "long", "loading", "offline", "approvefail", "expired", "tryagain"]

    private static var picked: String?

    /// Keeps `name` for the next screen opened, when it is a case and this runs in the simulator.
    static func pick(_ name: String?) {
        #if targetEnvironment(simulator)
        picked = name.flatMap { cases.contains($0) ? $0 : nil }
        #endif
    }

    /// The case picked by the link that opened the screen; nil reads the box.
    static var requested: PaiApprovalsFixture? {
        defer { picked = nil }
        return picked.map(PaiApprovalsFixture.init)
    }

    let name: String
    private(set) var rows: [PaiLogMessage] = []
    var loading: Bool { name == "loading" }
    var offline: Bool { name == "offline" }

    init(_ name: String) {
        self.name = name
        rows = Self.rows(name)
    }

    /// An answer as the box would take it: a moment, then done, or the refusal of the approvefail case.
    func answer(refuses: Bool? = nil) async throws {
        try await Task.sleep(for: .milliseconds(900))
        if refuses ?? (name == "approvefail") {
            throw PaiClientError(message: "no live tap for this card from this key", code: PaiSignCode.lapsed.rawValue)
        }
    }

    /// Try again: the box asks anew, so the lapsed step waits again with a fresh half hour.
    func retried(_ item: PaiApproval) {
        rows = rows.map { $0.id == item.run.id ? Self.row(Self.hetzner(failed: false)) : $0 }
    }

    // MARK: Data

    private struct Card {
        var id: Int
        var agent: String
        var goal: String
        var subtitle: String
        var icon: String
        var title: String
        var detail: [String]
        var change: [String: Any]
        var image: String? = nil
        var minutesLeft: Double
        var minutesAgo: Double
        var retry = false
        var myself = false
    }

    private static func rows(_ name: String) -> [PaiLogMessage] {
        var cards = [hetzner(failed: false), root(), dns()]
        switch name {
        case "empty", "loading": cards = []
        case "many": cards += [figma(), nda(), certs(), vat(), spf()]
        case "long":
            cards[0].goal = "Pay the Hetzner November invoice for the cloud servers and the storage box before the reminder fee kicks in on Monday"
            cards[0].title = "Pay €48.20 on accounts.hetzner.com for invoice R0024189017 using the company Visa card ending 4417, then download the receipt PDF to Files?"
            cards[0].detail = ["Clicks “Pay now” on the invoice page, confirms the card on the next page, waits for the receipt and saves it as Hetzner_2026-11_R0024189017_receipt.pdf",
                               "€48.20 · Visa •••• 4417 · Atma Gaming s.r.o.",
                               "https://accounts.hetzner.com/invoice/R0024189017/pay?lang=en&ref=reminder-email-2026-12-12"]
            cards[1].detail = ["DEBIAN_FRONTEND=noninteractive apt-get install -y --allow-downgrades tailscale=1.78.1 tailscale-archive-keyring=1.35.181",
                               "systemctl restart tailscaled && tailscale up --advertise-exit-node --accept-routes --ssh",
                               "1.76 drops the exit node after the box sleeps; 1.78.1 fixes it (tailscale/tailscale#14211)"]
        case "expired": cards[1].minutesLeft = -3
        case "tryagain": cards[0] = hetzner(failed: true)
        default: break
        }
        return cards.map(row)
    }

    private static func hetzner(failed: Bool) -> Card {
        Card(id: 9101, agent: "iris", goal: "Pay the Hetzner November invoice", subtitle: "accounts.hetzner.com", icon: "globe",
             title: failed ? "Not done: the approval lapsed" : "Pay €48.20 on accounts.hetzner.com?",
             detail: ["Clicks “Pay now” on invoice R0024189017", "€48.20 · Visa •••• 4417", "accounts.hetzner.com/invoice/R0024189017/pay"],
             change: ["approval": ["origin": "https://accounts.hetzner.com", "path": "/invoice/R0024189017/pay", "action": "click", "summary": "Pay €48.20"],
                      "page": ["host": "accounts.hetzner.com", "path": "/invoice/R0024189017/pay", "payment": ["amount": "€48.20", "payee": "Hetzner Online", "card": ["name": "Visa •••• 4417"]]]],
             image: "fixture:hetzner", minutesLeft: failed ? -2 : 26, minutesAgo: 2, retry: failed, myself: !failed)
    }

    private static func root() -> Card {
        Card(id: 9102, agent: "max", goal: "Update Tailscale on the box", subtitle: "root script", icon: "terminal",
             title: "Run “tailscale-update” as root on the box?",
             detail: ["apt-get install -y tailscale=1.78.1", "systemctl restart tailscaled", "1.76 drops the exit node after sleep"],
             change: ["executor": "pai-root", "op": ["connector": "pai-root", "op": "apply", "args": ["name": "tailscale-update"]]], minutesLeft: 4, minutesAgo: 6)
    }

    private static func dns() -> Card {
        Card(id: 9103, agent: "otto", goal: "Point docs.atmagaming.com at Vercel", subtitle: "Cloudflare DNS", icon: "globe",
             title: "Change a DNS record on atmagaming.com?",
             detail: ["CNAME docs → cname.vercel-dns.com", "was A docs → 168.119.42.7", "TTL auto · proxied off"],
             change: ["site": "atmagaming.com", "op": ["connector": "cloudflare", "op": "dns.update"]], minutesLeft: 55, minutesAgo: 0)
    }

    private static func figma() -> Card {
        Card(id: 9104, agent: "iris", goal: "Renew Figma Professional", subtitle: "checkout.stripe.com", icon: "globe", title: "Pay $144.00 on checkout.stripe.com?",
             detail: ["Clicks “Subscribe”", "$144.00 / year · Visa •••• 4417"],
             change: ["approval": ["origin": "https://checkout.stripe.com", "action": "click"], "page": ["host": "checkout.stripe.com", "payment": ["amount": "$144.00", "payee": "Figma"]]],
             image: "fixture:stripe", minutesLeft: 18, minutesAgo: 9, myself: true)
    }

    private static func nda() -> Card {
        Card(id: 9105, agent: "lena", goal: "Send the signed NDA to Petra", subtitle: "Gmail", icon: "external-link", title: "Send an email with an attachment?",
             detail: ["to petra.novakova@lumen.cz", "NDA – signed", "NDA_Atma_Lumen_signed.pdf"], change: ["op": ["connector": "gmail", "op": "send"]], minutesLeft: 40, minutesAgo: 12)
    }

    private static func certs() -> Card {
        Card(id: 9106, agent: "max", goal: "Rotate the box’s TLS keys", subtitle: "root script", icon: "terminal", title: "Run “certs-rotate” as root on the box?",
             detail: ["certbot renew --force-renewal", "systemctl reload caddy"], change: ["executor": "pai-root", "op": ["connector": "pai-root", "op": "apply", "args": ["name": "certs-rotate"]]],
             minutesLeft: 48, minutesAgo: 14)
    }

    private static func vat() -> Card {
        Card(id: 9107, agent: "lena", goal: "File the November VAT return", subtitle: "Datová schránka", icon: "globe", title: "Send “Přiznání k DPH 11/2026” to Finanční úřad pro hl. m. Prahu?",
             detail: ["DPHDP3_2026_11.xml"], change: ["datovka": ["subject": "Přiznání k DPH 11/2026", "boxId": "4trab5x", "boxName": "Finanční úřad pro hl. m. Prahu"]],
             minutesLeft: 22, minutesAgo: 20)
    }

    private static func spf() -> Card {
        Card(id: 9108, agent: "otto", goal: "Add SPF for the new mail sender", subtitle: "Cloudflare DNS", icon: "globe", title: "Change a DNS record on atmagaming.com?",
             detail: ["TXT @ v=spf1 include:_spf.resend.com ~all"], change: ["op": ["connector": "cloudflare", "op": "dns.create"]], minutesLeft: 58, minutesAgo: 25)
    }

    private static func row(_ card: Card) -> PaiLogMessage {
        let now = Date().timeIntervalSince1970 * 1000
        let hash = "fixture\(card.id)"
        var change = card.change
        change["hash"] = hash
        change["status"] = card.minutesLeft > 0 ? "pending" : "expired"
        change["expires"] = now + card.minutesLeft * 60_000
        change["agent"] = card.agent
        var buttons: [[String: Any]] = []
        if card.myself { buttons.append(["id": "self", "label": "I did it myself"]) }
        if card.retry { buttons.append(["id": "retry", "label": "Try again", "primary": true]) }
        var step: [String: Any] = ["id": "approve", "title": card.title, "state": card.minutesLeft > 0 ? "needs_you" : (card.retry ? "failed" : "needs_you"),
                                   "detail": card.detail, "buttons": buttons, "ask": ["kind": "approve", "hash": hash, "change": change],
                                   "startedAt": now - card.minutesAgo * 60_000]
        if let image = card.image { step["image"] = image }
        let run: [String: Any] = ["id": card.id, "owner": card.agent, "goal": card.goal, "subtitle": card.subtitle, "icon": card.icon,
                                  "state": "waiting", "steps": [step], "createdAt": now - card.minutesAgo * 60_000]
        let row: [String: Any] = ["id": card.id, "from": card.agent, "to": "user", "kind": "notice", "body": card.goal, "meta": ["run": run], "createdAt": now - card.minutesAgo * 60_000]
        let data = try! JSONSerialization.data(withJSONObject: row)
        return try! JSONDecoder().decode(PaiLogMessage.self, from: data)
    }
}

import Foundation
import PaiGlance
import SwiftUI
import UIKit

/// Sample cards for the Approvals screen, one set per case of its design mock (typical, empty, many, long, loading,
/// offline, a refused approve, expired). Simulator only: `paigram://approvals?case=<name>` picks one; on a device the
/// screen always reads the box.
@available(iOS 16.0, *)
final class PaiApprovalsFixture {
    static let cases = ["typical", "empty", "many", "long", "loading", "offline", "approvefail", "expired"]
    /// A step's image that stands for a page the fixture draws itself.
    static let page = "fixture:hetzner"

    /// The page a fixture's step pauses on, as a picture.
    @MainActor static var pageImage: UIImage? {
        let renderer = ImageRenderer(content: PaiApprovalFixturePage().frame(width: 320))
        renderer.scale = UIScreen.main.scale
        return renderer.uiImage
    }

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
    let rows: [PaiLogMessage]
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
    }

    private static func rows(_ name: String) -> [PaiLogMessage] {
        var cards = [hetzner(), root(), dns()]
        switch name {
        case "empty", "loading": cards = []
        case "many": cards += [storageBox(), nda(), certs(), vat(), spf()]
        case "long":
            cards[0].goal = "Pay the Hetzner November invoices for the cloud servers and the storage box before the reminder fee kicks in on Monday"
            cards[0].detail = ["Pays every open invoice on accounts.hetzner.com with the company Visa card ending 4417, then saves each receipt PDF to the inbox",
                               "Login Hetzner (viktor@accounts.hetzner.com) · Card RB Personal (Visa 4417) · up to €100.00 · 2 hours"]
            cards[1].detail = ["DEBIAN_FRONTEND=noninteractive apt-get install -y --allow-downgrades tailscale=1.78.1 tailscale-archive-keyring=1.35.181",
                               "systemctl restart tailscaled && tailscale up --advertise-exit-node --accept-routes --ssh",
                               "1.76 drops the exit node after the box sleeps; 1.78.1 fixes it (tailscale/tailscale#14211)"]
        case "expired": cards[1].minutesLeft = -3
        default: break
        }
        return cards.map(row)
    }

    /// A browser task's first grant: Hetzner's open invoices, with its login and a card.
    private static func hetzner() -> Card {
        let args: [String: Any] = [
            "grant": "4f1c0d1e-0000-4000-8000-000000000011", "task": "Pay all open invoices\n\nSave each receipt PDF", "sites": ["hetzner.com"],
            "vault": [["kind": "card", "item": "c1d2e3f4", "name": "RB Personal", "detail": "Visa 4417", "on": ["https://accounts.hetzner.com"]],
                      ["kind": "login", "item": "a1b2c3d4", "name": "Hetzner", "detail": "viktor@https://accounts.hetzner.com"]],
            "cap": ["amount": 10000, "currency": "EUR"], "spent": 0, "minutes": 120,
        ]
        return Card(id: 9101, agent: "iris", goal: "Pay all open invoices", subtitle: "hetzner.com · up to €100.00", icon: "globe",
                    title: "Your iPhone", detail: [], change: grant(31, agent: "iris", args: args, why: "The November invoices are due on Monday"),
                    minutesLeft: 26, minutesAgo: 2)
    }

    /// An Extend at a pause: the payment would pass the cap.
    private static func storageBox() -> Card {
        let args: [String: Any] = [
            "grant": "4f1c0d1e-0000-4000-8000-000000000013", "task": "Pay the Storage Box invoice", "sites": ["hetzner.com"],
            "vault": [["kind": "card", "item": "c1d2e3f4", "name": "RB Personal", "detail": "Visa 4417", "on": ["https://accounts.hetzner.com"]]],
            "cap": ["amount": 5000, "currency": "EUR"], "spent": 0, "minutes": 120,
            "extends": "4f1c0d1e-0000-4000-8000-000000000012", "adds": ["sites": [], "vault": [], "cap": 5000],
        ]
        return Card(id: 9104, agent: "iris", goal: "Pay the Storage Box invoice", subtitle: "hetzner.com · up to €40.00", icon: "globe",
                    title: "Pays €48.20: past the cap", detail: ["click “Pay now” · €48.20"],
                    change: grant(33, agent: "iris", args: args, why: "The invoice is €48.20, the cap is €40.00"), image: page, minutesLeft: 18, minutesAgo: 9)
    }

    private static func root() -> Card {
        Card(id: 9102, agent: "max", goal: "Update Tailscale on the box", subtitle: "root script", icon: "terminal",
             title: "Run “tailscale-update” as root on the box?",
             detail: ["apt-get install -y tailscale=1.78.1", "systemctl restart tailscaled", "1.76 drops the exit node after sleep"],
             change: op("max", connector: "pai-root", op: "apply", args: ["name": "tailscale-update"]), minutesLeft: 4, minutesAgo: 6)
    }

    private static func dns() -> Card {
        Card(id: 9103, agent: "otto", goal: "Point docs.atmagaming.com at Vercel", subtitle: "Cloudflare DNS", icon: "globe",
             title: "Change a DNS record on atmagaming.com?",
             detail: ["CNAME docs → cname.vercel-dns.com", "was A docs → 168.119.42.7", "TTL auto · proxied off"],
             change: op("otto", connector: "cloudflare", op: "dns.update", args: ["name": "docs"]), minutesLeft: 55, minutesAgo: 0)
    }

    private static func nda() -> Card {
        Card(id: 9105, agent: "lena", goal: "Send the signed NDA to Petra", subtitle: "Gmail", icon: "external-link", title: "Send an email with an attachment?",
             detail: ["to petra.novakova@lumen.cz", "NDA – signed", "NDA_Atma_Lumen_signed.pdf"], change: op("lena", connector: "gmail", op: "send", args: [:]),
             minutesLeft: 40, minutesAgo: 12)
    }

    private static func certs() -> Card {
        Card(id: 9106, agent: "max", goal: "Rotate the box’s TLS keys", subtitle: "root script", icon: "terminal", title: "Run “certs-rotate” as root on the box?",
             detail: ["certbot renew --force-renewal", "systemctl reload caddy"], change: op("max", connector: "pai-root", op: "apply", args: ["name": "certs-rotate"]),
             minutesLeft: 48, minutesAgo: 14)
    }

    private static func vat() -> Card {
        var change = op("lena", connector: "secrets", op: "datovka_send", args: ["subject": "Přiznání k DPH 11/2026"])
        change["datovka"] = ["subject": "Přiznání k DPH 11/2026", "boxId": "4trab5x", "boxName": "Finanční úřad pro hl. m. Prahu"]
        return Card(id: 9107, agent: "lena", goal: "File the November VAT return", subtitle: "Datová schránka", icon: "globe", title: "Send “Přiznání k DPH 11/2026” to Finanční úřad pro hl. m. Prahu?",
                    detail: ["DPHDP3_2026_11.xml"], change: change, minutesLeft: 22, minutesAgo: 20)
    }

    private static func spf() -> Card {
        Card(id: 9108, agent: "otto", goal: "Add SPF for the new mail sender", subtitle: "Cloudflare DNS", icon: "globe", title: "Change a DNS record on atmagaming.com?",
             detail: ["TXT @ v=spf1 include:_spf.resend.com ~all"], change: op("otto", connector: "cloudflare", op: "dns.create", args: [:]), minutesLeft: 58, minutesAgo: 25)
    }

    /// An op card's fields: its op and its record.
    private static func op(_ agent: String, connector: String, op: String, args: [String: Any], why: String = "") -> [String: Any] {
        ["op": ["connector": connector, "op": op, "args": args],
         "record": ["kind": "op", "agent": agent, "connector": connector, "op": op, "args": args, "reason": why]]
    }

    /// A browser task's grant card for task `task`.
    private static func grant(_ task: Int, agent: String, args: [String: Any], why: String) -> [String: Any] {
        var change = op(agent, connector: PaiGrant.connector, op: PaiGrant.op, args: args, why: why)
        change["grant"] = ["taskId": task]
        return change
    }

    private static func row(_ card: Card) -> PaiLogMessage {
        let now = Date().timeIntervalSince1970 * 1000
        let hash = "fixture\(card.id)"
        var change = card.change
        change["hash"] = hash
        change["status"] = card.minutesLeft > 0 ? "pending" : "expired"
        change["expires"] = now + card.minutesLeft * 60_000
        change["agent"] = card.agent
        var step: [String: Any] = ["id": "approve", "title": card.title, "state": "needs_you",
                                   "detail": card.detail, "ask": ["kind": "approve", "hash": hash, "change": change],
                                   "startedAt": now - card.minutesAgo * 60_000]
        if let image = card.image { step["image"] = image }
        let run: [String: Any] = ["id": card.id, "owner": card.agent, "goal": card.goal, "subtitle": card.subtitle, "icon": card.icon,
                                  "state": "waiting", "steps": [step], "createdAt": now - card.minutesAgo * 60_000]
        let row: [String: Any] = ["id": card.id, "from": card.agent, "to": "user", "kind": "notice", "body": card.goal, "meta": ["run": run], "createdAt": now - card.minutesAgo * 60_000]
        let data = try! JSONSerialization.data(withJSONObject: row)
        return try! JSONDecoder().decode(PaiLogMessage.self, from: data)
    }
}

/// The page a fixture's step pauses on, drawn as a small web page.
@available(iOS 16.0, *)
private struct PaiApprovalFixturePage: View {
    var body: some View {
        let red = Color(red: 0.84, green: 0.05, blue: 0.18)
        VStack(alignment: .leading, spacing: 0) {
            Text("🔒 accounts.hetzner.com/invoice/R0024189017/pay")
                .font(.system(size: 9)).foregroundStyle(Color(white: 0.35)).lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(white: 0.95))
            VStack(alignment: .leading, spacing: 4) {
                Text("HETZNER").font(.system(size: 12, weight: .bold)).foregroundStyle(red)
                Text("Invoice R0024189017").font(.system(size: 11, weight: .semibold)).foregroundStyle(.black)
                ForEach([("Cloud CX32 · Nov 2026", "€40.51"), ("VAT 19%", "€7.69"), ("Total", "€48.20")], id: \.0) { row in
                    HStack { Text(row.0); Spacer(); Text(row.1) }.font(.system(size: 10)).foregroundStyle(.black)
                    Divider()
                }
                Text("Pay now").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(red, in: RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.orange, style: StrokeStyle(lineWidth: 2, dash: [4, 3])).padding(-3))
                    .padding(.top, 4)
            }
            .padding(12)
        }
        .background(Color.white)
    }
}

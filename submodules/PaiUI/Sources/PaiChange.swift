import Foundation
import PaiGlance

/// A change card (`GET /changes/<hash>`, and a run's approve step, `PaiRun.Ask.approve`): what the box says of it, and
/// the record its hash is over (`record`), from which alone the card's screen is built and the signature's challenge
/// made (`PaiApprove`, `PaiChangeCheck`).
public struct PaiChange: Codable, Equatable {
    public struct Operation: Codable, Equatable {
        public let connector: String?
        public let op: String?
        public let args: JSONValue?
    }

    public struct Page: Codable, Equatable {
        /// A payment the change makes: how much, to whom, with which card.
        public struct Payment: Codable, Equatable {
            public struct Card: Codable, Equatable {
                public let name: String
            }

            public let amount: String
            public let payee: String
            public let card: Card?
        }

        public let host: String?
        public let path: String?
        public let changes: JSONValue?
        public let clickTarget: JSONValue?
        public let before: JSONValue?
        public let payment: Payment?
    }

    /// A datovka (ISDS) send: its subject and the recipient box.
    public struct Datovka: Codable, Equatable {
        public let subject: String
        public let boxId: String
        public let boxName: String?
    }

    /// A browser step's approval (docs/browser.md in pai): where, what it clicks, and the card's two or three lines.
    public struct Approval: Codable, Equatable {
        public let origin: String?
        public let path: String?
        public let action: String?
        public let summary: String?
    }

    /// What pai's reviewer says of a root script (`vet-script.ts`).
    public struct Vet: Codable, Equatable {
        public let verdict: String
        public let what: String
        public let risk: String
    }

    public let hash: String
    public let status: String
    /// Epoch milliseconds.
    public let expires: Double?
    public let executor: String?
    public let agent: String?
    public let site: String?
    public let reason: String?
    public let op: Operation?
    public let page: Page?
    public let datovka: Datovka?
    public let approval: Approval?
    public let record: PaiCanonical.Value?
    /// pai's reviewer's verdict on a root script: shown as its, never part of what is signed.
    public let vet: Vet?

    public var isPending: Bool { status == "pending" }

    /// The one line it shows: a yes/no question, as the web's `change-question.ts` builds it. A payment's is always its
    /// amount and payee; else `headline` when it is a question, else one from the record.
    public func question(headline: String?) -> String {
        if let pay = page?.payment { return "Pay \(pay.amount) to \(pay.payee)\(pay.card.map { " with \($0.name)" } ?? "")?" }
        if let headline = headline?.paiNonEmpty, headline.hasSuffix("?") { return headline }
        if let page {
            let what = (page.changes?.array ?? []).compactMap { $0["label"]?.string?.paiNonEmpty ?? $0["field"]?.string }.joined(separator: ", ")
            return "Change \(what.paiNonEmpty ?? "settings") on \(page.host ?? "the site")?"
        }
        if let datovka { return "Send “\(datovka.subject)” to \(datovka.boxName ?? datovka.boxId)?" }
        if let op {
            let arg = { (key: String) in op.args?[key]?.string?.paiNonEmpty }
            if op.connector == "secrets", op.op?.range(of: "sign", options: .caseInsensitive) != nil { return "Sign in to \(arg("site") ?? "the site")?" }
            if op.connector == "pai-root" { return "Run “\(arg("name") ?? op.op ?? "a script")” as root on the box?" }
            return "Approve \([op.connector, op.op].compactMap { $0 }.joined(separator: " "))?"
        }
        return "Approve the change on \(site ?? "the site")?"
    }
}

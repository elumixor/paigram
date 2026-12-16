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

    /// A datovka (ISDS) send: its subject and the recipient box.
    public struct Datovka: Codable, Equatable {
        public let subject: String
        public let boxId: String
        public let boxName: String?
    }

    /// A browser task's grant card: the task it is for (`POST /browser-tasks/<taskId>/grant` amends it before his tap).
    /// What it grants is read from the record only.
    public struct Grant: Codable, Equatable {
        public let taskId: Int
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
    public let datovka: Datovka?
    public let grant: Grant?
    public let record: PaiCanonical.Value?
    /// pai's reviewer's verdict on a root script: shown as its, never part of what is signed.
    public let vet: Vet?

    public var isPending: Bool { status == "pending" }

    /// A browser task's grant, by its record.
    public var isGrant: Bool { record.flatMap(PaiChangeCheck.signKind) == .grant }

    /// The one line it shows: a yes/no question, as the web's `change-question.ts` builds it. A grant's is always its
    /// own, from the record he signs; else `headline` when it is a question, else one from the record.
    public func question(headline: String?) -> String {
        if let record, isGrant { return PaiGrantFormat.question(record) }
        if let headline = headline?.paiNonEmpty, headline.hasSuffix("?") { return headline }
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

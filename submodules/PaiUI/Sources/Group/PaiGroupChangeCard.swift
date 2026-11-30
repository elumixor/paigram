import SwiftUI

/// A change an agent asks to make that waits for his passkey (`meta.change`, pai's `changes.ts`): one plain question
/// (the box's headline when it is one, else built from the record, as the web's `change-question.ts` does), its state
/// with the time left, and while pending Deny and Review. Review opens the whole change (`paiChangeController`: every
/// detail the passkey signs, then Approve), so approving is never blind. Deny leaves every indicator at once
/// (`PaiSettled`) and comes back with the reason if the box refuses. The box's redraw comes as `message.updated`. A
/// decided or expired card is its head line only, muted.
@available(iOS 16.0, *)
struct PaiGroupChangeCard: View {
    let row: PaiLogMessage
    let change: PaiChange
    let review: (String) -> Void
    /// His Deny, until the row's redraw says so.
    @State private var denied = false
    @State private var error: String?

    private static let waiting = "Waiting for you"
    /// A closed card's state: a pending one past its time has expired, whatever the record still says.
    private static let closed = ["approved": "Approved", "denied": "Denied", "expired": "Expired", "used": "Done", "withdrawn": "Withdrawn"]

    var body: some View {
        if change.isPending, !denied {
            TimelineView(.periodic(from: .now, by: 1)) { context in card(at: context.date) }
        } else {
            card(at: Date())
        }
    }

    private func card(at now: Date) -> some View {
        let left = change.expires.map { Date(timeIntervalSince1970: $0 / 1000).timeIntervalSince(now) } ?? 0
        let open = change.isPending && !denied && left > 0
        let status = denied ? "denied" : change.isPending && !open ? "expired" : change.status
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(open ? Color.paiWaiting : .secondary)
                    .frame(width: 28, height: 28).background((open ? Color.paiWaiting : Color.secondary).opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.question(change, headline: row.meta.headline))
                        .font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(open ? "\(Self.waiting) · \(Self.timeLeft(left))" : Self.closed[status] ?? status.capitalized)
                        .font(.caption).foregroundStyle(open ? Color.paiWaiting : .secondary)
                }
            }
            if open {
                HStack(spacing: 8) {
                    Button("Deny", role: .destructive, action: deny)
                        .buttonStyle(.bordered)
                    Button { review(change.hash) } label: {
                        Label("Review & approve", systemImage: "person.badge.key.fill")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .font(.footnote.weight(.semibold))
                .controlSize(.small)
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(12)
        .frame(maxWidth: 340, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.paiWaiting.opacity(open ? 0.5 : 0), lineWidth: 1))
        .opacity(open ? 1 : 0.75)
    }

    private func deny() {
        let key = "change:\(change.hash)"
        denied = true
        error = nil
        PaiSettled.add(key)
        Task { @MainActor in
            do {
                try await PaiPasskeys.deny(change.hash)
            } catch {
                denied = false
                PaiHost.store.unsettle(key)
                self.error = error.localizedDescription
            }
        }
    }

    /// "3h left" past an hour, else "12:05 left".
    private static func timeLeft(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds)
        return whole >= 3600 ? "\(whole / 3600)h left" : String(format: "%d:%02d left", whole / 60, whole % 60)
    }

    /// The card's one line: a yes/no question.
    static func question(_ change: PaiChange, headline: String?) -> String {
        if let headline = headline?.trimmingCharacters(in: .whitespacesAndNewlines), headline.hasSuffix("?") { return headline }
        if let page = change.page {
            let what = (page.changes?.array ?? []).compactMap { $0["label"]?.string?.paiNonEmpty ?? $0["field"]?.string }.joined(separator: ", ")
            return "Change \(what.paiNonEmpty ?? "settings") on \(page.host ?? "the site")?"
        }
        if let op = change.op {
            let arg = { (key: String) in op.args?[key]?.string?.paiNonEmpty }
            if op.connector == "secrets", op.op?.range(of: "sign", options: .caseInsensitive) != nil { return "Sign in to \(arg("site") ?? "the site")?" }
            if op.connector == "pai-root" { return "Run “\(arg("name") ?? op.op ?? "a script")” as root on the box?" }
            return "Approve \([op.connector, op.op].compactMap { $0 }.joined(separator: " "))?"
        }
        return "Approve the change on \(change.site ?? "the site")?"
    }
}

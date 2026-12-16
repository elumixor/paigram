import SwiftUI

/// What a waiting step asks of him, by its kind: an approval (the card's question, its time left, Deny and Approve,
/// which opens the card's screen, as a tap on the question does; Face ID signs there; a browser task's grant also
/// "Change cap or time", `PaiGrantAmend`; then the step's own buttons: Retry, Edit, Stop), a one-time code (one field
/// iOS fills from the SMS, sent once full), an approval in another app (the number big, a countdown, its buttons: Send
/// again), a choice, an instruction or the live view (the question, its buttons), a text (starting as the ask's `value`,
/// his task to edit, in a field that grows with its lines; else one sent on return; a password is taken only on pai's
/// own page).
@available(iOS 16.0, *)
struct PaiGroupRunAsk: View {
    let step: PaiRun.Step
    let ask: PaiRun.Ask
    let now: Date
    @ObservedObject var presser: PaiRunPresser

    @State private var typed = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch ask {
        case let .approve(hash, change):
            approve(hash: hash, change: change)
        case let .code(sentTo, length, expiresAt, wrong):
            code(sentTo: sentTo, length: length, expiresAt: expiresAt, wrong: wrong)
        case let .confirmOnPhone(digits, expiresAt):
            phone(digits: digits, expiresAt: expiresAt)
        case let .choice(question):
            VStack(alignment: .leading, spacing: 6) {
                if question != step.title { questionText(question) }
                PaiRunButtons(step: step, presser: presser)
            }
        case let .input(question, secret, value):
            input(question: question, secret: secret, value: value)
        case let .instruction(text):
            VStack(alignment: .leading, spacing: 6) {
                questionText(text)
                PaiRunButtons(step: step, presser: presser)
            }
        case let .liveView(url, text):
            liveView(url: url, text: text)
        }
    }

    private func questionText(_ text: String) -> some View {
        Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Approve

    private func approve(hash: String, change: PaiChange) -> some View {
        let left = change.expires.map { $0 / 1000 - now.timeIntervalSince1970 } ?? 0
        let open = change.isPending && left > 0
        return VStack(alignment: .leading, spacing: 8) {
            Button { presser.approve(step, hash: hash) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(change.question(headline: step.title)).font(.footnote.weight(.semibold)).foregroundStyle(.primary)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "info.circle").font(.caption).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .disabled(!open || presser.busy != nil)
            .accessibilityHint("Opens the card's screen: everything Face ID signs")
            Text(open ? "Waiting for you · \(PaiRunClock.left(change.expires ?? 0, now: now)) left" : change.isPending ? "Expired" : change.status.capitalized)
                .font(.caption).foregroundStyle(open ? Color.paiWaiting : .secondary)
            if open {
                HStack(spacing: 8) {
                    Button("Deny", role: .destructive) { presser.deny(step, hash: hash) }
                        .buttonStyle(.bordered)
                    Button { presser.approve(step, hash: hash) } label: {
                        Label("Approve", systemImage: "iphone")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .font(.footnote.weight(.semibold))
                .controlSize(.small)
                .disabled(presser.busy != nil)
                if change.isGrant, change.grant != nil {
                    Button(change.record?["args"]?["cap"]?.object == nil ? "Change time" : "Change cap or time") { PaiGrantAmend.open(change) }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                        .disabled(presser.busy != nil)
                }
            }
            PaiRunButtons(step: step, presser: presser)
        }
    }

    // MARK: Code

    private func code(sentTo: String?, length: Int?, expiresAt: Double?, wrong: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let sentTo { Text("Sent to \(sentTo)") }
                if let expiresAt { Text("\(PaiRunClock.left(expiresAt, now: now)) left").monospacedDigit() }
            }
            .font(.caption).foregroundStyle(.secondary)
            if wrong {
                Text("That code was wrong. Try the new one.").font(.caption).foregroundStyle(.red)
            }
            TextField(length.map { String(repeating: "–", count: $0) } ?? "Code", text: $typed)
                .textContentType(.oneTimeCode)
                .keyboardType(.numberPad)
                .font(.system(.title3, design: .monospaced).weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(presser.busy != nil)
                .onChange(of: typed) { value in
                    let digits = String(value.filter(\.isNumber).prefix(length ?? .max))
                    if digits != value { typed = digits }
                    if let length, digits.count == length { submit() }
                }
                .onSubmit(submit)
            PaiRunButtons(step: step, presser: presser, text: typed.paiNonEmpty)
        }
    }

    // MARK: Phone

    private func phone(digits: String?, expiresAt: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(digits?.paiNonEmpty ?? "Tap Yes")
                    .font(digits?.paiNonEmpty == nil ? .title2.weight(.bold) : .system(size: 40, weight: .bold).monospacedDigit())
                Text(PaiRunClock.left(expiresAt, now: now)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(digits?.paiNonEmpty == nil ? "Approve it in the app on your phone." : "Tap this number in the app on your phone.")
                .font(.caption).foregroundStyle(.secondary)
            PaiRunButtons(step: step, presser: presser)
        }
    }

    // MARK: Input

    @ViewBuilder private func input(question: String, secret: Bool, value: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            questionText(question)
            if secret {
                Text("A password is taken only on pai's page in the browser.").font(.caption).foregroundStyle(.secondary)
            } else {
                Group {
                    if let value {
                        TextField("Answer", text: $typed, axis: .vertical)
                            .lineLimit(1...Self.textLines)
                            .onAppear { if typed.isEmpty { typed = value } }
                    } else {
                        TextField("Answer", text: $typed).onSubmit(submit)
                    }
                }
                .font(.footnote)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(presser.busy != nil)
                PaiRunButtons(step: step, presser: presser, text: typed.paiNonEmpty)
            }
        }
    }

    /// A text field grows with its lines up to this many, then scrolls.
    private static let textLines = 8

    // MARK: Live view

    private func liveView(url: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            questionText(text)
            if let link = URL(string: url) {
                Button { openURL(link) } label: {
                    Label("Open the live view", systemImage: "safari")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            PaiRunButtons(step: step, presser: presser)
        }
    }

    /// Sends what he typed with the step's submit button; the field empties for the next try.
    private func submit() {
        guard let text = typed.paiNonEmpty, let button = step.submit, presser.busy == nil else { return }
        typed = ""
        presser.press(step, button, text: text)
    }
}

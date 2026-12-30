import SwiftUI

/// One step of a run's log: its state mark, its title (a `$ ` command in monospace), the time it took (ticking while it
/// runs or waits), Watch live while it is unfinished and has a live view (`PaiLiveView`), a link, then indented under it
/// his answer, what it asks while it waits (`PaiGroupRunAsk`; a code or a phone check after its line, which names the
/// tab's origin), its buttons once finished or while it runs, its line ("Starting…" while his answer is on its way, a
/// refusal in red), its progress, its screenshot and its detail. Both stay behind Details even during an attempt.
@available(iOS 16.0, *)
struct PaiGroupRunStep: View {
    let step: PaiRun.Step
    let now: Date
    @ObservedObject var presser: PaiRunPresser

    var compact = false
    @State private var detailOpen = false
    @Environment(\.openURL) private var openURL

    /// How far a step's marks and body sit in from the card's edge.
    static let indent: CGFloat = 24
    private static let detailHeight: CGFloat = 160
    private static let shotHeight: CGFloat = 220

    private var busy: Bool { presser.busy == step.id }
    private var showsDetail: Bool { detailOpen }
    /// What Details folds: the detail, and the screenshot.
    private var hasMore: Bool { !step.detail.isEmpty || step.image != nil }

    /// A code or a phone check: its line names the tab's origin, so it comes before the ask.
    private var originFirst: Bool {
        switch step.waiting {
        case .code?, .confirmOnPhone?: return true
        default: return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !compact { titleLine }
            VStack(alignment: .leading, spacing: 6) {
                if let answer = step.answer {
                    Text("\(answer.fromChat ? "Answered from your chat" : "You answered"): \(answer.text)")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if originFirst, let line {
                    Text(line).font(.caption.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                }
                if let warning = step.retryWarning {
                    Text(warning).font(.caption.weight(.semibold)).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let ask = step.waiting {
                    PaiGroupRunAsk(step: step, ask: ask, now: now, presser: presser)
                } else if step.state.isFinished || step.state == .running {
                    PaiRunButtons(step: step, presser: presser)
                }
                statusLine
                if let progress = step.progress, !step.state.isFinished {
                    ProgressView(value: max(0, min(1, progress))).tint(.accentColor)
                }
                if let image = step.disclosedImage(showsDetail) {
                    PaiAuthedImage(path: image)
                        .frame(maxWidth: .infinity, maxHeight: Self.shotHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityLabel("Screenshot of the page")
                }
                if showsDetail, !step.detail.isEmpty {
                    detail
                }
            }
            .padding(.leading, compact ? 0 : Self.indent)
        }
    }

    private var titleLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            mark.frame(width: Self.indent - 6, alignment: .leading)
            Text(step.title)
                .font(step.title.hasPrefix("$ ") ? .system(.footnote, design: .monospaced) : .footnote.weight(.semibold))
                .foregroundStyle(step.state == .skipped || step.state == .pending ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let took = PaiRunClock.took(step, now: now) {
                Text(took).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            if step.live != nil, !step.state.isFinished {
                Button { presser.watch(step) } label: {
                    Label("Watch live", systemImage: "play.rectangle").font(.caption.weight(.semibold))
                }
                .buttonStyle(PaiPressStyle())
            }
            if let link = step.url.flatMap(URL.init(string:)) {
                Button { openURL(link) } label: { Image(systemName: "arrow.up.right.square").font(.caption) }
                    .buttonStyle(PaiPressStyle())
                    .accessibilityLabel("Open")
            }
        }
    }

    @ViewBuilder private var mark: some View {
        switch step.state {
        case .pending: Image(systemName: "circle").font(.caption).foregroundStyle(.secondary)
        case .running: ProgressView().controlSize(.mini)
        case .done: Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.octagon.fill").font(.caption).foregroundStyle(.red)
        case .skipped: Image(systemName: "minus.circle").font(.caption).foregroundStyle(.secondary)
        case .needsYou: Image(systemName: "hand.raised.fill").font(.caption).foregroundStyle(Color.paiWaiting)
        }
    }

    /// The step's line, unless it only repeats the question its ask draws.
    private var line: String? {
        guard let message = step.message?.paiNonEmpty, message != step.retryWarning else { return nil }
        if compact && !originFirst && step.retryWarning != nil { return nil }
        return step.waiting?.question == message ? nil : message
    }

    @ViewBuilder private var statusLine: some View {
        let error = presser.errors[step.id]
        let after = originFirst ? nil : line
        if error != nil || busy || after != nil || hasMore {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if busy { ProgressView().controlSize(.mini) }
                Text(error ?? (busy ? "Starting…" : after ?? ""))
                    .font(.caption).foregroundStyle(error != nil ? Color.red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if hasMore {
                    Button { withAnimation(.easeOut(duration: 0.2)) { detailOpen = !showsDetail } } label: {
                        Label(showsDetail ? "Hide" : "Details", systemImage: showsDetail ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(PaiPressStyle())
                }
            }
        }
    }

    private var detail: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(step.detail.enumerated()), id: \.offset) { index, text in
                        Text(text.isEmpty ? " " : text).id(index)
                    }
                }
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(8)
            }
            .frame(maxHeight: Self.detailHeight)
            .fixedSize(horizontal: false, vertical: true)
            .background(Color(.tertiarySystemFill).opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onAppear { scroll.scrollTo(step.detail.count - 1, anchor: .bottom) }
            .onChange(of: step.detail.count) { scroll.scrollTo($0 - 1, anchor: .bottom) }
        }
    }
}

/// A step's buttons: a press goes to the box with what he typed into the step's field (`text`), a link opens.
@available(iOS 16.0, *)
struct PaiRunButtons: View {
    let step: PaiRun.Step
    @ObservedObject var presser: PaiRunPresser
    var text: String? = nil
    @Environment(\.openURL) private var openURL

    var body: some View {
        if !step.buttons.isEmpty {
            PaiFlowLayout(spacing: 6) {
                ForEach(step.buttons) { button in
                    Button { tap(button) } label: {
                        HStack(spacing: 5) {
                            if let symbol = PaiRun.symbol(button.icon) ?? (button.url != nil ? "arrow.up.right.square" : nil) {
                                Image(systemName: symbol)
                            }
                            Text(button.label)
                        }
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(button.primary ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
                        .foregroundStyle(button.primary ? Color.white : Color.primary)
                    }
                    .buttonStyle(PaiPressStyle())
                    .disabled(button.url == nil && presser.busy != nil)
                }
            }
        }
    }

    private func tap(_ button: PaiRun.Button) {
        if let link = button.url.flatMap(URL.init(string:)) {
            openURL(link)
        } else {
            presser.press(step, button, text: text)
        }
    }
}

/// A run's clocks: the time a step took (ticking while it runs or waits), and the time left to a deadline.
enum PaiRunClock {
    /// "8s", "2:05", "1h 04m"; nil before it started.
    static func took(_ step: PaiRun.Step, now: Date) -> String? {
        guard let start = step.startedAt, step.state != .pending else { return nil }
        let end = step.endedAt ?? (step.state.isFinished ? start : now.timeIntervalSince1970 * 1000)
        return span(max(0, (end - start) / 1000))
    }

    /// "4:59" to an epoch-ms deadline, "0:00" past it.
    static func left(_ until: Double, now: Date) -> String {
        let seconds = Int(max(0, until / 1000 - now.timeIntervalSince1970))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    static func span(_ seconds: Double) -> String {
        let whole = Int(seconds)
        if whole < 60 { return "\(whole)s" }
        if whole < 3600 { return String(format: "%d:%02d", whole / 60, whole % 60) }
        return String(format: "%dh %02dm", whole / 3600, whole % 3600 / 60)
    }
}

import SwiftUI

/// A run (`PaiRun`, `meta.run`): the one card for multi-step work, redrawn in place on `message.updated`. Its head is
/// the goal (icon, the subtitle and who runs it when not the row's own agent), its state and, while a step waits on
/// him, Cancel (a second tap within 4 s confirms). Then its steps as a log (`PaiGroupRunStep`), and how it ended. A run
/// that ended well folds to its head; a tap on the head opens it again. Browser runs start as a tappable line.
/// Clocks tick only while a visible step runs or waits.
@available(iOS 16.0, *)
struct PaiGroupRunCard: View {
    let row: PaiLogMessage
    let run: PaiRun
    /// Who runs it, when not the row's own agent.
    let owner: String?

    @StateObject private var presser: PaiRunPresser
    @State private var unfolded = false

    private static let stateText: [PaiRun.State: String] = [.running: "Running", .waiting: "Waiting for you", .done: "Done", .failed: "Failed", .cancelled: "Cancelled"]

    init(row: PaiLogMessage, run: PaiRun, owner: String?) {
        self.row = row
        self.run = run
        self.owner = owner
        self._presser = StateObject(wrappedValue: PaiRunPresser(run: run.id))
    }

    private var folded: Bool { run.state.isEnded && run.state != .failed && !unfolded }
    private var visibleSteps: [PaiRun.Step] { run.visibleSteps(expanded: unfolded) }
    private var ticking: Bool { visibleSteps.contains { $0.state == .running || $0.state == .needsYou } }

    var body: some View {
        Group {
            if ticking {
                TimelineView(.periodic(from: .now, by: 1)) { context in card(now: context.date) }
            } else {
                card(now: Date())
            }
        }
        .onChange(of: run) { presser.redrawn($0) }
    }

    private func card(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if run.compactBrowser {
                browserHead
            } else {
                head
            }
            if !folded || !visibleSteps.isEmpty {
                if let error = presser.errors[PaiRunPresser.runError] {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                ForEach(visibleSteps) { step in
                    if unfolded || !run.compactBrowser { Divider() }
                    PaiGroupRunStep(step: step, now: now, presser: presser, compact: run.compactBrowser && !unfolded)
                }
                if run.state.isEnded, (!run.compactBrowser || unfolded), let result = run.result?.paiNonEmpty {
                    Text(result).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var browserHead: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { unfolded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "globe").foregroundStyle(tone)
                        Text(run.goal).lineLimit(unfolded ? nil : 1)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Text(run.state == .running ? "Working…" : run.waitsOnYou ? "Review" : Self.stateText[run.state] ?? "")
                            .font(.caption).foregroundStyle(tone).fixedSize()
                        Image(systemName: unfolded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(unfolded ? "Hide task details" : "Show task details and steps")
                if run.waitsOnYou, unfolded { cancelButton }
            }
            if unfolded {
                if let meta = metaLine {
                    Text(meta).font(.caption).foregroundStyle(.secondary)
                }
                if let detail = run.description?.paiNonEmpty, detail != run.goal {
                    Text(detail).font(.footnote).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var head: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: PaiRun.symbol(run.icon) ?? "list.bullet.rectangle")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(tone)
                .frame(width: 28, height: 28).background(tone.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(run.goal).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                if let meta = metaLine, !folded {
                    Text(meta).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Text(Self.stateText[run.state] ?? "").font(.caption.weight(.medium)).foregroundStyle(tone)
            }
            Spacer(minLength: 4)
            if run.waitsOnYou {
                cancelButton
            } else if run.state.isEnded {
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(folded ? 0 : 180))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if run.state.isEnded { withAnimation(.easeOut(duration: 0.2)) { unfolded.toggle() } } }
    }

    private var metaLine: String? {
        [run.subtitle?.paiNonEmpty, owner.map { "by \($0)" }].compactMap { $0 }.joined(separator: " · ").paiNonEmpty
    }

    private var tone: Color {
        switch run.state {
        case .running: return .accentColor
        case .waiting: return .paiWaiting
        case .done: return .green
        case .failed: return .red
        case .cancelled: return .secondary
        }
    }

    private var cancelButton: some View {
        Button(action: presser.cancel) {
            Label(presser.confirmingCancel ? "Cancel run?" : "Cancel", systemImage: "xmark")
                .labelStyle(.titleAndIcon)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(presser.confirmingCancel ? Color.red : Color(.tertiarySystemFill), in: Capsule())
                .foregroundStyle(presser.confirmingCancel ? Color.white : Color.primary)
        }
        .buttonStyle(PaiPressStyle())
        .accessibilityLabel("Cancel the run")
    }
}

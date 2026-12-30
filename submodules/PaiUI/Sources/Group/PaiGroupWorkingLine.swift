import SwiftUI

/// An agent at work, where its answer will land: its face in a turning ring and one line on an incoming bubble, its name
/// in its hue and Working… until expanded to the tool and the time since the turn began ("Reading STATE.md · 12s"). A tap opens what the turn did so far, a line per tool;
/// once it answers, the same tools ride in the answer's bubble (`PaiTurnLead`).
@available(iOS 16.0, *)
struct PaiGroupWorkingLine: View {
    let agent: PaiAgent?
    let slug: String
    let turn: PaiGroupStore.Turn
    let openProfile: (String) -> Void
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.paiLook) private var look

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button { openProfile(slug) } label: {
                AgentFace(who: agent.map(AgentFace.Who.of) ?? .init(slug: slug, name: slug, avatar: nil), size: PaiGroupRow.face)
                    .overlay(PaiWorkingRing())
            }
            .buttonStyle(PaiPressStyle())
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) { open.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(agent?.name ?? slug).font(.caption.weight(.semibold)).foregroundStyle(PaiAgentColor.name(slug))
                        TimelineView(.periodic(from: turn.since, by: 1)) { context in
                            Text(open ? "\(current) · \(Self.elapsed(context.date.timeIntervalSince(turn.since)))" : "Working…")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(look.incoming.secondary)
                                .lineLimit(1)
                        }
                        if !turn.tools.isEmpty {
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(look.incoming.secondary)
                                .rotationEffect(.degrees(open ? 180 : 0))
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color(look.incoming.fill.first ?? .secondarySystemBackground), in: Capsule())
                }
                .buttonStyle(.plain)
                if open, !turn.tools.isEmpty {
                    PaiToolList(tools: turn.tools)
                        .padding(10)
                        .paiCardSurface(look)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            Spacer(minLength: 36)
        }
        .padding(.top, 6)
    }

    /// What it does now: the tool under way, else thinking.
    private var current: String {
        turn.tools.last.map(PaiToolSummary.title) ?? "Thinking…"
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s < 60 ? "\(s)s" : "\(s / 60)m \(s % 60)s"
    }
}

/// A ring of the accent turning around a face while its agent works; still with less motion.
@available(iOS 16.0, *)
private struct PaiWorkingRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.7)
            .stroke(AngularGradient(colors: [Color.accentColor.opacity(0), Color.accentColor], center: .center), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .padding(-3)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { turning = true }
            }
    }
}

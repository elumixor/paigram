import SwiftUI

/// The chips under the header, Telegram glass over the wallpaper: All, Pending (only what waits on his action, with how
/// much), then one per open agent in tree order with its face, name, unread count and an orange dot while it waits on
/// him. A tap shows that agent alone, a long press adds it or takes it out, none on means every agent; Pending narrows
/// whatever they show. What he writes goes to every agent on (`PaiGroupStore.send`).
@available(iOS 16.0, *)
struct PaiGroupFilters: View {
    @ObservedObject var store: PaiStore
    @ObservedObject var chat: PaiGroupStore
    @State private var needs = PaiChat.needs

    private var agents: [PaiAgent] {
        let open = Set(store.agents.filter { !$0.isClosed }.map(\.slug))
        return PaiChat.treeOrder().filter { open.contains($0.slug) }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                PaiFilterChip(title: "All", agent: nil, symbol: nil, unread: 0, waiting: false, on: chat.filters.isEmpty && !chat.pendingOnly, tap: chat.showAll)
                PaiFilterChip(title: "Pending", agent: nil, symbol: "hand.raised.fill", unread: PaiGroupStore.pendingCount(needs, filters: chat.filters), waiting: false, on: chat.pendingOnly, tap: chat.togglePending)
                ForEach(agents) { agent in
                    PaiFilterChip(title: agent.name, agent: agent, symbol: nil, unread: chat.unread(agent), waiting: needs.contains { $0.agent == agent.slug }, on: chat.filters.contains(agent.slug)) {
                        chat.select(agent: agent.slug)
                    } longPress: {
                        chat.toggle(agent: agent.slug)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
        }
        .onReceive(NotificationCenter.default.publisher(for: PaiChat.needsChanged)) { _ in needs = PaiChat.needs }
    }
}

/// One chip: a tap, and a long press where it has one; it squashes when pressed, its unread count pops in and out and
/// bumps each time it grows.
@available(iOS 16.0, *)
private struct PaiFilterChip: View {
    let title: String
    let agent: PaiAgent?
    let symbol: String?
    let unread: Int
    let waiting: Bool
    let on: Bool
    let tap: () -> Void
    var longPress: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var presses = 0
    /// How many times the count grew while shown, and the count last seen.
    @State private var growths = 0
    @State private var seen = 0

    var body: some View {
        label
            .contentShape(Capsule())
            .onTapGesture { press(tap) }
            .onLongPressGesture(minimumDuration: Self.holdFor) { if let longPress { press(longPress) } }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            .accessibilityActions {
                if let longPress {
                    Button(on ? "Remove from selection" : "Add to selection") { press(longPress) }
                }
            }
            .onAppear { seen = unread }
            .onChange(of: unread) { now in
                if now > seen { growths += 1 }
                seen = now
            }
    }

    private static let holdFor: Double = 0.35

    private func press(_ action: () -> Void) {
        UISelectionFeedbackGenerator().selectionChanged()
        action()
        presses += 1
    }

    private var label: some View {
        HStack(spacing: 6) {
            if let agent {
                AgentFace(who: .of(agent), size: 22)
                    .overlay(alignment: .topTrailing) {
                        if waiting {
                            Circle().fill(Color.paiWaiting).frame(width: 8, height: 8)
                                .overlay(Circle().stroke(.white, lineWidth: 1.5))
                                .offset(x: 2, y: -2)
                        }
                    }
            }
            if let symbol {
                Image(systemName: symbol).font(.caption.weight(.semibold)).foregroundStyle(Color.paiWaiting)
            }
            Text(title).font(.subheadline.weight(on ? .semibold : .medium)).lineLimit(1)
            if unread > 0 {
                Text(unread > 99 ? "99+" : "\(unread)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.accentColor, in: Capsule())
                    .modifier(PaiBump(trigger: growths, scale: 1.25))
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            }
        }
        .padding(.leading, agent == nil ? 12 : 5)
        .padding(.trailing, 12)
        .frame(height: 34)
        .background(on ? Color.accentColor.opacity(0.22) : .clear, in: Capsule())
        .paiGlass(in: Capsule())
        .overlay(Capsule().stroke(on ? Color.accentColor.opacity(0.6) : .clear, lineWidth: 1))
        .foregroundStyle(on ? Color.primary : Color.secondary)
        .modifier(PaiBump(trigger: presses, scale: 0.88))
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.6), value: unread)
    }
}

/// A short bump each time `trigger` changes: out to `scale` and sprung back; with Reduce Motion a brief fade instead.
@available(iOS 16.0, *)
private struct PaiBump: ViewModifier {
    let trigger: Int
    let scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var out = false

    private static let outFor: TimeInterval = 0.12

    func body(content: Content) -> some View {
        content
            .scaleEffect(out && !reduceMotion ? scale : 1)
            .opacity(out && reduceMotion ? 0.45 : 1)
            .onChange(of: trigger) { _ in
                withAnimation(.easeOut(duration: Self.outFor)) { out = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.outFor) {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.5)) { out = false }
                }
            }
    }
}

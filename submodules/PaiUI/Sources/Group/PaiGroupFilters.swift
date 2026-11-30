import SwiftUI

/// The chips under the header: All, then one per open agent in tree order with its face, name, unread count and an
/// orange dot while it waits on him. Any number can be on, none means every agent; they narrow the view only, what he
/// writes still goes to the box for all of them.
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
                PaiFilterChip(title: "All", agent: nil, unread: 0, waiting: false, on: chat.filters.isEmpty) {
                    chat.filters = []
                }
                ForEach(agents) { agent in
                    PaiFilterChip(title: agent.name, agent: agent, unread: chat.unread(agent), waiting: needs.contains { $0.agent == agent.slug }, on: chat.filters.contains(agent.slug)) {
                        if chat.filters.contains(agent.slug) {
                            chat.filters.removeAll { $0 == agent.slug }
                        } else {
                            chat.filters.append(agent.slug)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .background(.bar)
        .onReceive(NotificationCenter.default.publisher(for: PaiChat.needsChanged)) { _ in needs = PaiChat.needs }
    }
}

/// One chip: it bounces when pressed, its unread count pops in and out.
@available(iOS 16.0, *)
private struct PaiFilterChip: View {
    let title: String
    let agent: PaiAgent?
    let unread: Int
    let waiting: Bool
    let on: Bool
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bump = false

    var body: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            toggle()
            guard !reduceMotion else { return }
            bump = true
            withAnimation(.spring(response: 0.3, dampingFraction: 0.45)) { bump = false }
        } label: {
            HStack(spacing: 6) {
                if let agent {
                    AgentFace(who: .of(agent), size: 22)
                        .overlay(alignment: .topTrailing) {
                            if waiting {
                                Circle().fill(Color.paiWaiting).frame(width: 8, height: 8)
                                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1.5))
                                    .offset(x: 2, y: -2)
                            }
                        }
                }
                Text(title).font(.subheadline.weight(on ? .semibold : .medium)).lineLimit(1)
                if unread > 0 {
                    Text(unread > 99 ? "99+" : "\(unread)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.accentColor, in: Capsule())
                        .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                }
            }
            .padding(.leading, agent == nil ? 14 : 5)
            .padding(.trailing, 12)
            .frame(height: 32)
            .background(on ? Color.accentColor.opacity(0.16) : Color(.tertiarySystemFill), in: Capsule())
            .overlay(Capsule().stroke(on ? Color.accentColor.opacity(0.45) : .clear, lineWidth: 1))
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .scaleEffect(bump ? 0.88 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.6), value: unread)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

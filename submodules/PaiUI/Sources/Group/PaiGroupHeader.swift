import SwiftUI

/// The group chat's top bar, Telegram's floating glass: back, a capsule with the faces of who is shown, "Pai" (or the
/// chosen agents' names) and who is at work, the usage ring, and a call (the web's audio icon) open only while exactly
/// one agent is chosen.
@available(iOS 16.0, *)
struct PaiGroupHeader: View {
    @ObservedObject var store: PaiStore
    @ObservedObject var chat: PaiGroupStore
    let team: Bool
    let back: () -> Void
    let openProfile: (String) -> Void
    let openApprovals: () -> Void
    @State private var showsUsage = false
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let control: CGFloat = 44

    private var shown: [PaiAgent] {
        let open = store.agents.filter { !$0.isClosed }
        return chat.filters.isEmpty ? open : chat.filters.compactMap(store.agent)
    }

    private var title: String {
        if chat.filters.isEmpty { return chat.pendingOnly ? "Pending" : "Pai" }
        return shown.map(\.name).joined(separator: ", ")
    }

    private var subtitle: String {
        let busy = shown.filter(\.isBusy).count
        let waiting = Set(PaiChat.needs.compactMap(\.agent)).intersection(shown.map(\.slug)).count
        var parts: [String] = []
        if busy > 0 { parts.append("\(busy) working") }
        if waiting > 0 { parts.append("\(waiting) waiting on you") }
        if parts.isEmpty { parts.append(shown.count == 1 ? (shown[0].role ?? "agent") : "\(shown.count) agents") }
        return parts.joined(separator: " · ")
    }

    /// Cards waiting on his approval.
    private var approvals: Int { PaiChat.needs.filter(\.isApproval).count }

    /// The one agent a call reaches: only while exactly one is chosen, as on the web.
    private var callee: PaiAgent? {
        chat.filters.count == 1 ? store.agent(chat.filters[0]) : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            PaiConversationHeader(back: back) {
                Button {
                    if let callee { openProfile(callee.slug) }
                    else { toggleOptions() }
                } label: {
                    VStack(spacing: 0) {
                        Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                        HStack(spacing: 4) {
                            Text(subtitle).font(.system(size: 13)).lineLimit(1).contentTransition(.opacity)
                        }
                        .foregroundStyle(.secondary)
                    }.frame(minWidth: 96, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            } actions: {
                Button(action: toggleOptions) {
                    if let callee {
                        AgentFace(who: .of(callee), size: 40).frame(width: 44, height: 44).paiGlass(in: Circle())
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: expanded ? "chevron.up" : "ellipsis")
                                    .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                    .frame(width: 17, height: 17).background(Color.accentColor, in: Circle())
                            }
                    } else {
                        Image(systemName: expanded ? "chevron.up" : "ellipsis")
                            .font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44).paiGlass(in: Circle())
                    }
                }
                .buttonStyle(PaiPressStyle())
                .accessibilityLabel(expanded ? "Hide chat options" : "Chat options, filters and calls")
                .accessibilityValue(approvals > 0 ? "\(approvals) approvals" : "")
            }
            if expanded {
                tools.transition(.opacity.combined(with: .move(edge: .top)))
            }
            if team || expanded || chat.filters.count != 1 || chat.pendingOnly {
                PaiGroupFilters(store: store, chat: chat)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: PaiChat.usageChanged)) { _ in store.objectWillChange.send() }
        .onReceive(NotificationCenter.default.publisher(for: PaiChat.needsChanged)) { _ in store.objectWillChange.send() }
    }

    private func toggleOptions() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.88)) { expanded.toggle() }
    }

    private var tools: some View {
        HStack(spacing: 0) {
            Button(action: openApprovals) {
                Image(systemName: "person.badge.key").font(.system(size: 16, weight: .semibold))
                    .frame(width: Self.control, height: Self.control)
                    .overlay(alignment: .topTrailing) {
                        if approvals > 0 {
                            Text("\(approvals)").font(.caption2.weight(.bold)).monospacedDigit().foregroundStyle(.white)
                                .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16)
                                .background(Color.paiWaiting, in: Capsule())
                                .offset(x: -4, y: 5)
                        }
                    }
            }
            .buttonStyle(PaiPressStyle())
            .accessibilityLabel(approvals > 0 ? "Approvals, \(approvals) waiting" : "Approvals")
            PaiUsageRing(usage: PaiChat.usage)
                .onTapGesture { showsUsage = true }
                .popover(isPresented: $showsUsage) { PaiUsageSheet(usage: PaiChat.usage) }
                .accessibilityAddTraits(.isButton)
            Button {
                if let callee { PaiCall.shared.start(agent: callee.slug) }
            } label: {
                Image(systemName: "waveform").font(.system(size: 17, weight: .semibold))
                    .frame(width: Self.control, height: Self.control)
            }
            .buttonStyle(PaiPressStyle())
            .disabled(callee == nil)
            .opacity(callee == nil ? 0.35 : 1)
            .accessibilityLabel(callee.map { "Call \($0.name)" } ?? "Call: choose one agent first")
        }
        .padding(.leading, 2)
        .paiGlass(in: Capsule())
    }
}

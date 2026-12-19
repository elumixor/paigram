import SwiftUI

/// The group chat's top bar, Telegram's floating glass: back, a capsule with the faces of who is shown, "Pai" (or the
/// chosen agents' names) and who is at work, the usage ring, and a call (the web's audio icon) open only while exactly
/// one agent is chosen.
@available(iOS 16.0, *)
struct PaiGroupHeader: View {
    @ObservedObject var store: PaiStore
    @ObservedObject var chat: PaiGroupStore
    let showsFilters: Bool
    @Binding var expanded: Bool
    let openProfile: (String) -> Void
    let openApprovals: () -> Void
    @State private var showsUsage = false
    @State private var slowRefresh = false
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
        if slowRefresh && chat.refreshing { return "Updating messages…" }
        if chat.error != nil { return "Refresh failed · Retry" }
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
            PaiChatNavigation(title: title, subtitle: subtitle, tap: {
                if chat.error != nil && !chat.refreshing { chat.reload() }
                else if let callee { openProfile(callee.slug) }
                else { toggleOptions() }
            }, options: (optionsLabel, toggleOptions)) {
                Button(action: toggleOptions) {
                    if let callee {
                        AgentFace(who: .of(callee), size: 38).frame(width: 44, height: 44)
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: expanded ? "chevron.up" : "ellipsis")
                                    .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                    .frame(width: 17, height: 17).background(Color.accentColor, in: Circle())
                            }
                    } else {
                        Image(systemName: expanded ? "chevron.up" : "ellipsis")
                            .font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44)
                    }
                }
                .buttonStyle(PaiPressStyle())
                .overlay(alignment: .bottomLeading) {
                    if slowRefresh && chat.refreshing && !chat.rows.isEmpty {
                        ProgressView().controlSize(.mini).padding(2).background(.regularMaterial, in: Circle())
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel(expanded ? "Hide chat options" : "Chat options, filters and calls")
                .accessibilityValue(approvals > 0 ? "\(approvals) approvals" : "")
            }
            if expanded {
                tools.transition(.opacity.combined(with: .move(edge: .top)))
            }
            if showsFilters {
                PaiGroupFilters(store: store, chat: chat)
            }
        }
        .task(id: chat.refreshing) {
            guard chat.refreshing else { return }
            slowRefresh = false
            do { try await Task.sleep(nanoseconds: 500_000_000) } catch { return }
            slowRefresh = !chat.rows.isEmpty
        }
        .onReceive(NotificationCenter.default.publisher(for: PaiChat.usageChanged)) { _ in store.objectWillChange.send() }
        .onReceive(NotificationCenter.default.publisher(for: PaiChat.needsChanged)) { _ in store.objectWillChange.send() }
    }

    private var optionsLabel: String {
        let label = expanded ? "Hide chat options" : "Chat options, filters and calls"
        return approvals > 0 ? "\(label), \(approvals) approvals" : label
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

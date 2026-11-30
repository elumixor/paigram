import SwiftUI

/// The group chat's top bar: back, the faces of who is shown with "Pai" (or the filtered agents' names) and who is at
/// work under it, the usage ring and a call to the one agent shown (pai when several are).
@available(iOS 16.0, *)
struct PaiGroupHeader: View {
    @ObservedObject var store: PaiStore
    @ObservedObject var chat: PaiGroupStore
    let back: () -> Void
    let openProfile: (String) -> Void
    @State private var showsUsage = false

    private var shown: [PaiAgent] {
        let open = store.agents.filter { !$0.isClosed }
        return chat.filters.isEmpty ? open : chat.filters.compactMap(store.agent)
    }

    private var title: String {
        chat.filters.isEmpty ? "Pai" : shown.map(\.name).joined(separator: ", ")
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

    var body: some View {
        HStack(spacing: 10) {
            Button(action: back) {
                Image(systemName: "chevron.left").font(.system(size: 19, weight: .semibold)).frame(width: 34, height: 44)
            }
            .buttonStyle(PaiPressStyle())
            .accessibilityLabel("Back")
            Button {
                if shown.count == 1 { openProfile(shown[0].slug) }
            } label: {
                HStack(spacing: 10) {
                    PaiFaceStack(agents: Array(shown.prefix(3)), size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.headline).lineLimit(1)
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            .contentTransition(.opacity)
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 4)
            PaiUsageRing(usage: PaiChat.usage)
                .onTapGesture { showsUsage = true }
                .popover(isPresented: $showsUsage) { PaiUsageSheet(usage: PaiChat.usage) }
            Button {
                PaiCall.shared.start(agent: shown.count == 1 ? shown[0].slug : PaiChat.rootSlug)
            } label: {
                Image(systemName: "phone.fill").font(.system(size: 17, weight: .semibold)).frame(width: 40, height: 44)
            }
            .buttonStyle(PaiPressStyle())
            .accessibilityLabel("Call")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.bar)
        .onReceive(NotificationCenter.default.publisher(for: PaiChat.usageChanged)) { _ in store.objectWillChange.send() }
        .onReceive(NotificationCenter.default.publisher(for: PaiChat.needsChanged)) { _ in store.objectWillChange.send() }
    }
}

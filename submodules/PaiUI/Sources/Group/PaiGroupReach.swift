import SwiftUI

/// The 👀 chip under his message: the faces of the other agents it reached; a tap spells out who acts on it and who
/// only knows of it.
@available(iOS 16.0, *)
struct PaiReachedChip: View {
    let reached: PaiLogMessage.Meta.Reached
    @ObservedObject var store: PaiStore
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func names(_ slugs: [String]) -> String {
        ListFormatter.localizedString(byJoining: slugs.map { store.agent($0)?.name ?? $0 })
    }

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.7)) { open.toggle() }
        } label: {
            HStack(spacing: 5) {
                Text("👀").font(.caption)
                if open {
                    Text(summary).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                } else {
                    PaiFaceStack(agents: reached.all.prefix(4).compactMap(store.agent), size: 18)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(PaiPressStyle())
        .accessibilityLabel(summary)
    }

    private var summary: String {
        var parts: [String] = []
        if !reached.act.isEmpty { parts.append("\(names(reached.act)) \(reached.act.count == 1 ? "acts" : "act")") }
        let knows = reached.know.filter { !reached.act.contains($0) }
        if !knows.isEmpty { parts.append("\(names(knows)) \(knows.count == 1 ? "knows" : "know")") }
        return parts.joined(separator: " · ")
    }
}

/// Where his message went when it reached a dev session: its title, and "via" the agent that forwarded it.
@available(iOS 16.0, *)
struct PaiRoutePill: View {
    let route: PaiLogMessage.Meta.Route
    @ObservedObject var store: PaiStore

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "hammer.fill").font(.system(size: 9, weight: .bold))
            Text(route.title?.paiNonEmpty ?? "Dev session").lineLimit(1)
            if route.by == "agent", let agent = route.agent {
                Text("via \(store.agent(agent)?.name ?? agent)").foregroundStyle(.secondary)
            }
        }
        .font(.caption2.weight(.medium))
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color(.tertiarySystemFill), in: Capsule())
    }
}

import SwiftUI

/// The 👀 chip under his message: the faces of the agents that only keep it in mind (those that act on it are the
/// destination line, `PaiDestinationLine`); a tap names them.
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
                    PaiFaceStack(agents: knows.prefix(4).compactMap(store.agent), size: 18)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(PaiPressStyle())
        .accessibilityLabel(summary)
    }

    private var knows: [String] { reached.know }

    private var summary: String { "Keeping it in mind: \(names(knows))" }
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

/// Where his message was sent, the line under his bubble (pai's `protocol/route.ts` `destinationOf`, drawn by the box as
/// `destination`): "›", then the one agent that took it (face and name) or the several (their faces), then "#" and
/// each thread it went into. Sent to everyone, the box draws nothing and neither does this.
@available(iOS 16.0, *)
struct PaiDestinationLine: View {
    let destination: PaiLogMessage.Destination
    static let face: CGFloat = 16

    static func who(_ agent: PaiLogMessage.Destination.Agent) -> AgentFace.Who {
        AgentFace.Who(slug: agent.id, name: agent.name, avatar: PaiAvatars.address(agent.avatar))
    }

    /// Read out: "Sent to Viktor and Lena, in #Fio DIP".
    static func label(_ destination: PaiLogMessage.Destination) -> String {
        var parts: [String] = []
        if !destination.agents.isEmpty { parts.append("Sent to \(ListFormatter.localizedString(byJoining: destination.agents.map(\.name)))") }
        if !destination.threads.isEmpty { parts.append("in \(destination.threads.map { "#\($0.title)" }.joined(separator: ", "))") }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 4) {
            Text("›").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            if destination.agents.count == 1, let agent = destination.agents.first {
                AgentFace(who: Self.who(agent), size: Self.face)
                Text(agent.name).font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
            } else if !destination.agents.isEmpty {
                HStack(spacing: -Self.face * 0.3) {
                    ForEach(destination.agents, id: \.id) { agent in
                        AgentFace(who: Self.who(agent), size: Self.face)
                            .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1))
                    }
                }
            }
            ForEach(destination.threads, id: \.id) { thread in
                Text("#\(thread.title)").font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Color(.tertiarySystemFill), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.label(destination))
        .accessibilityIdentifier("route-to")
    }
}

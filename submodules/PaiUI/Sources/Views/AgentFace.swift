import SwiftUI
import SwiftSignalKit

/// An agent's portrait in a circle, its initials on its colour until the portrait loads; who it is (`Who.of`), and
/// up to three of them overlapping (`PaiFaceStack`).
@available(iOS 16.0, *)
struct AgentFace: View {
    struct Who: Equatable {
        let slug: String
        let name: String
        let avatar: String?
    }

    let who: Who
    let size: CGFloat
    @State private var loaded: (url: String, image: UIImage)?

    var body: some View {
        ZStack {
            if let image = who.avatar.flatMap(PaiAvatars.cached) ?? (loaded?.url == who.avatar ? loaded?.image : nil) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(uiImage: PaiAvatars.placeholder(name: who.name, slug: who.slug, size: size)).resizable()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: who.avatar) {
            guard let url = who.avatar, PaiAvatars.cached(url) == nil else { return }
            if let stored = PaiAgentPeers.storedPortrait(url: url) {
                loaded = (url, stored)
                return
            }
            let image = await withCheckedContinuation { continuation in
                let _ = PaiAvatars.image(url).startStandalone(next: { continuation.resume(returning: $0) })
            }
            if !Task.isCancelled, let image { loaded = (url, image) }
        }
    }
}

/// Up to three faces overlapping, the first on top; a lone face for one agent.
@available(iOS 16.0, *)
struct PaiFaceStack: View {
    let agents: [PaiAgent]
    let size: CGFloat

    var body: some View {
        let face = agents.count > 1 ? size * 0.72 : size
        ZStack(alignment: .leading) {
            ForEach(Array(agents.enumerated().reversed()), id: \.element.slug) { index, agent in
                AgentFace(who: .of(agent), size: face)
                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1.5))
                    .offset(x: CGFloat(index) * face * 0.45)
            }
        }
        .frame(width: agents.isEmpty ? size : face + CGFloat(max(0, agents.count - 1)) * face * 0.45, height: size, alignment: .leading)
    }
}

@available(iOS 16.0, *)
extension AgentFace.Who {
    /// An agent's face, its portrait at its absolute address.
    static func of(_ agent: PaiAgent) -> AgentFace.Who {
        AgentFace.Who(slug: agent.slug, name: agent.name, avatar: PaiAvatars.address(agent.avatar))
    }

    /// The face of an agent by its slug, from the list the chat keeps; its initials when the list does not have it.
    static func of(_ slug: String) -> AgentFace.Who {
        PaiChat.agent(slug).map(of) ?? AgentFace.Who(slug: slug, name: slug, avatar: nil)
    }
}

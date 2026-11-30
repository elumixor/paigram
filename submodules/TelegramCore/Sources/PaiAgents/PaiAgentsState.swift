import Foundation
import Postbox
import SwiftSignalKit

/// One of pai's agents as the app knows it from `/agents`; the app hands the list over (`TelegramEngine.PaiAgents.update`),
/// so TelegramCore never reads that route itself.
public struct PaiAgentInfo: Codable, Equatable {
    public let slug: String
    public let name: String
    /// The line under the name on its profile.
    public let role: String?
    /// An absolute address of the agent's portrait, set once the app stored it at `paiAgentAvatarResource(url:)`.
    public let avatar: String?
    public let parent: String?
    /// Closed or done.
    public let closed: Bool

    public init(slug: String, name: String, role: String?, avatar: String?, parent: String?, closed: Bool) {
        self.slug = slug
        self.name = name
        self.role = role
        self.avatar = avatar
        self.parent = parent
        self.closed = closed
    }
}

/// What this device keeps of pai's agents: the agents, each a peer that is only an identity (portrait, name, role)
/// for its profile.
public struct PaiAgentsState: Codable, Equatable {
    public var agents: [PaiAgentInfo]
    /// The agent chats an earlier build kept on the device (local history under a "pai" row) are cleared.
    public var cleared: Bool?
    /// pai's log rows the 0.4.3-0.4.5 builds stored in the pai bot's forum topics are cleared (`clearPaiBotLog`).
    public var botLogCleared: Bool?
    /// The Pai row of the chat list as last written (`updatePaiGroupRow`).
    public var groupRow: PaiGroupRowInfo?

    public static let empty = PaiAgentsState(agents: [], cleared: nil, botLogCleared: nil, groupRow: nil)

    public func agent(slug: String) -> PaiAgentInfo? {
        return self.agents.first(where: { $0.slug == slug })
    }

    public func agent(peerId: PeerId) -> PaiAgentInfo? {
        return self.agents.first(where: { paiAgentPeerId(slug: $0.slug) == peerId })
    }
}

func currentPaiAgentsState(transaction: Transaction) -> PaiAgentsState {
    return transaction.getPreferencesEntry(key: PreferencesKeys.paiAgentsState)?.get(PaiAgentsState.self) ?? .empty
}

func updatePaiAgentsState(transaction: Transaction, _ f: (PaiAgentsState) -> PaiAgentsState) {
    transaction.updatePreferencesEntry(key: PreferencesKeys.paiAgentsState, { entry in
        return PreferencesEntry(f(entry?.get(PaiAgentsState.self) ?? .empty))
    })
}

/// Agent peers share the local `Email` namespace (a peer namespace is 3 bits, all taken) in an id range no email
/// contact reaches.
private let paiAgentIdBase: Int64 = 1 << 52

public extension PeerId {
    /// One of pai's agents: a local user peer, its profile; its chat is the app's group chat.
    var isPaiAgent: Bool {
        return self.namespace == Namespaces.Peer.Email && self.id._internalGetInt64Value() >= paiAgentIdBase
    }
}

public func paiAgentPeerId(slug: String) -> PeerId {
    let hash = UInt64(bitPattern: BoxMessageIds.globallyUniqueId(key: "pai-agent:\(slug)")) & 0xffffffff
    return PeerId(namespace: Namespaces.Peer.Email, id: PeerId.Id._internalFromInt64Value(paiAgentIdBase | Int64(hash)))
}

/// Where the app stores an agent's portrait, scaled down: pai serves 1024² PNGs over 1 MB, which reach the screens
/// cut at 1 MB when fetched as an `HttpReferenceMediaResource`.
public func paiAgentAvatarResource(url: String) -> LocalFileMediaResource {
    return LocalFileMediaResource(fileId: BoxMessageIds.globallyUniqueId(key: "pai-avatar:\(url)"))
}

/// The agent as a user peer: portrait as its photo, rewritten only when its name or picture changed. It is in no
/// chat list: it has no chat of its own.
func storePaiAgentPeer(transaction: Transaction, agent: PaiAgentInfo) {
    let peerId = paiAgentPeerId(slug: agent.slug)
    let picture: [TelegramMediaImageRepresentation] = agent.avatar.map { [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 256, height: 256), resource: paiAgentAvatarResource(url: $0), progressiveSizes: [], immediateThumbnailData: nil)] } ?? []
    let current = transaction.getPeer(peerId) as? TelegramUser
    if current?.firstName != agent.name || current?.photo != picture {
        let user = TelegramUser(id: peerId, accessHash: nil, firstName: agent.name, lastName: nil, username: nil, phone: nil, photo: picture, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        transaction.updatePeersInternal([user], update: { _, updated in
            return updated
        })
    }
    if case .notIncluded = transaction.getPeerChatListInclusion(peerId) {
    } else {
        transaction.updatePeerChatListInclusion(peerId, inclusion: .notIncluded)
    }
}

/// An agent chat an earlier build kept on the device: its history goes and it leaves the chat list.
func clearPaiAgentChat(transaction: Transaction, slug: String) {
    let peerId = paiAgentPeerId(slug: slug)
    transaction.clearHistory(peerId, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .just([Namespaces.Message.Box]), forEachMedia: nil)
    if case .notIncluded = transaction.getPeerChatListInclusion(peerId) {
    } else {
        transaction.updatePeerChatListInclusion(peerId, inclusion: .notIncluded)
    }
}

/// pai's log rows the 0.4.3-0.4.5 builds stored in the pai bot's forum topics: `Box` messages in a Telegram user's
/// chat, which no other build ever wrote there. The bot's peer is not kept any more, so every user chat in the chat
/// lists holding any loses them, with the topics' history holes.
func clearPaiBotLog(transaction: Transaction) {
    for groupId in [PeerGroupId.root, Namespaces.PeerGroup.archive] {
        for peer in transaction.getChatListPeers(groupId: groupId, filterPredicate: nil, additionalFilter: nil) where peer.id.namespace == Namespaces.Peer.CloudUser {
            guard transaction.getTopPeerMessageId(peerId: peer.id, namespace: Namespaces.Message.Box) != nil else {
                continue
            }
            var threads = Set<Int64>()
            transaction.withAllMessages(peerId: peer.id, namespace: Namespaces.Message.Box) { message in
                if let threadId = message.threadId {
                    threads.insert(threadId)
                }
                return true
            }
            transaction.clearHistory(peer.id, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .just([Namespaces.Message.Box]), forEachMedia: nil)
            for threadId in threads {
                transaction.removeHole(peerId: peer.id, threadId: threadId, namespace: Namespaces.Message.Box, space: .everywhere, range: 1 ... Int32.max - 1)
            }
        }
    }
}

/// The agents the app read from pai (`/agents`): agent peers made or updated; what earlier builds kept on the device
/// (agent chats, the bot topics' log) goes, once.
func updatePaiAgents(postbox: Postbox, agents: [PaiAgentInfo]) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Void in
        let previous = currentPaiAgentsState(transaction: transaction)
        var state = previous
        if state.cleared != true {
            for slug in Set((state.agents + agents).map(\.slug)) {
                clearPaiAgentChat(transaction: transaction, slug: slug)
            }
            state.cleared = true
        }
        if state.botLogCleared != true {
            clearPaiBotLog(transaction: transaction)
            state.botLogCleared = true
        }
        if state.agents != agents {
            for agent in agents {
                storePaiAgentPeer(transaction: transaction, agent: agent)
            }
            state.agents = agents
        }
        if state != previous {
            updatePaiAgentsState(transaction: transaction, { _ in state })
        }
    }
}

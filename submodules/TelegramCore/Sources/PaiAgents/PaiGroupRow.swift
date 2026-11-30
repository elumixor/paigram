import Foundation
import Postbox
import SwiftSignalKit

/// The Pai row of the chat list as the app reads it from pai: the group chat's newest line and the count of the agents'
/// words he has not read. The app hands it over (`TelegramEngine.PaiAgents.updateGroupRow`); nil while signed out.
public struct PaiGroupRowInfo: Codable, Equatable {
    /// The line as the row shows it, its author's name first for an agent's ("Lena: …").
    public let text: String
    /// His own line: the row draws it as sent by him.
    public let outgoing: Bool
    /// When it was said, ms since 1970.
    public let date: Int64
    public let unread: Int32
    /// The portrait of pai's root agent, once the app stored it at `paiAgentAvatarResource(url:)`.
    public let avatar: String?

    public init(text: String, outgoing: Bool, date: Int64, unread: Int32, avatar: String?) {
        self.text = text
        self.outgoing = outgoing
        self.date = date
        self.unread = unread
        self.avatar = avatar
    }
}

/// The Pai row's peer: a local user in the agents' id range (so it is bridged, never sent to Telegram), its chat the
/// app's group chat.
public let paiGroupPeerId: PeerId = paiAgentPeerId(slug: "pai-group-chat")

private let paiGroupTitle = "Pai"

public extension PeerId {
    /// The Pai row of the chat list: tapping it opens the app's group chat.
    var isPaiGroup: Bool {
        return self == paiGroupPeerId
    }
}

/// The row drawn from `row`: the peer, one message holding the newest line and the unread count; nil takes it out of
/// the chat list. Written only when it changed.
func updatePaiGroupRow(postbox: Postbox, accountPeerId: PeerId, row: PaiGroupRowInfo?) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Void in
        let previous = currentPaiAgentsState(transaction: transaction)
        guard previous.groupRow != row else {
            return
        }
        transaction.clearHistory(paiGroupPeerId, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .just([Namespaces.Message.Box]), forEachMedia: nil)
        if let row {
            storePaiGroupPeer(transaction: transaction, avatar: row.avatar)
            let id = MessageId(peerId: paiGroupPeerId, namespace: Namespaces.Message.Box, id: BoxMessageIds.base(date: row.date))
            let timestamp = Int32(clamping: row.date / 1000)
            let (tags, globalTags) = tagsForStoreMessage(incoming: !row.outgoing, attributes: [], media: [], textEntities: nil, isPinned: false)
            let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: timestamp, flags: row.outgoing ? [] : [.Incoming], tags: tags, globalTags: globalTags, localTags: [], forwardInfo: nil, authorId: row.outgoing ? accountPeerId : paiGroupPeerId, text: row.text, attributes: [], media: [])
            let _ = transaction.addMessages([message], location: .Random)
            resetBoxReadState(transaction: transaction, peerId: paiGroupPeerId, unread: row.unread, oldestUnread: row.unread > 0 ? row.date : nil)
            if case .notIncluded = transaction.getPeerChatListInclusion(paiGroupPeerId) {
                transaction.updatePeerChatListInclusion(paiGroupPeerId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            }
        } else {
            transaction.updatePeerChatListInclusion(paiGroupPeerId, inclusion: .notIncluded)
        }
        updatePaiAgentsState(transaction: transaction, { state in
            var state = state
            state.groupRow = row
            return state
        })
    }
}

/// The row's peer, "Pai" with the root agent's portrait, rewritten only when the portrait changed.
private func storePaiGroupPeer(transaction: Transaction, avatar: String?) {
    let picture: [TelegramMediaImageRepresentation] = avatar.map { [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 256, height: 256), resource: paiAgentAvatarResource(url: $0), progressiveSizes: [], immediateThumbnailData: nil)] } ?? []
    let current = transaction.getPeer(paiGroupPeerId) as? TelegramUser
    guard current?.firstName != paiGroupTitle || current?.photo != picture else {
        return
    }
    let user = TelegramUser(id: paiGroupPeerId, accessHash: nil, firstName: paiGroupTitle, lastName: nil, username: nil, phone: nil, photo: picture, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    transaction.updatePeersInternal([user], update: { _, updated in
        return updated
    })
}

import AccountContext
import Display
import PaiUI
import TelegramCore
import TelegramPresentationData
import UIKit

/// A normal Telegram chat list item with a transient preview. Nothing is written to
/// Postbox. The enclosing button owns the portrait, gestures and accessible actions.
@available(iOS 16.0, *)
final class WorkspaceChatListRow: UIView, PaiRowRendering {
    private let context: AccountContext
    private weak var list: ChatListNode?
    private let node = ChatListItemNode()
    private var summary: PaiRowSummary?
    private var presentation: PresentationData?
    private var width: CGFloat = 0
    private var highlighted = false

    init(context: AccountContext, list: ChatListNode) {
        self.context = context
        self.list = list
        super.init(frame: .zero)
        // The portrait is a SwiftUI overlay. Draw its labels in the same frame.
        node.titleNode.displaysAsynchronously = false
        node.textNode.textNode.displaysAsynchronously = false
        node.dateNode.displaysAsynchronously = false
        node.isAccessibilityElement = false
        node.view.accessibilityElementsHidden = true
        addSubview(node.view)
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(summary: PaiRowSummary, highlighted: Bool, presentation: PresentationData) {
        if self.summary != summary || self.presentation !== presentation {
            self.summary = summary
            self.presentation = presentation
            width = 0
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
        if self.highlighted != highlighted {
            self.highlighted = highlighted
            node.setHighlighted(highlighted, at: .zero, animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        render(width: size.width)
        return node.contentSize
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        render(width: bounds.width)
        node.frame = bounds
    }

    private func render(width: CGFloat) {
        guard width > 0, self.width != width, let summary, let list, let interaction = list.interaction else { return }
        self.width = width
        let peer = EnginePeer.user(TelegramUser(id: PaiAgentList.peerId(slug: "workspace:" + summary.key),
            accessHash: nil, firstName: summary.title, lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            subscriberCount: nil, verificationIconFileId: nil))
        let timestamp = Int32(min(Double(Int32.max), max(0, (summary.milliseconds ?? 0) / 1000)))
        let message = EngineMessage(stableId: 1, stableVersion: 0,
            id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1),
            globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp,
            flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
            author: peer, text: summary.preview, attributes: [], media: [], peers: [peer.id: peer],
            associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let counters = EnginePeerReadCounters(incomingReadId: 0, outgoingReadId: 0, count: Int32(clamping: summary.count), markedUnread: false)
        let content = ChatListItemContent.PeerData(messages: [message], peer: EngineRenderedPeer(peer: peer),
            threadInfo: nil, combinedReadState: counters, isRemovedFromTotalUnreadCount: false, presence: nil,
            hasUnseenMentions: false, hasUnseenReactions: false, hasUnseenPollVotes: false, draftState: nil,
            mediaDraftContentType: nil, inputActivities: nil, promoInfo: nil, ignoreUnreadBadge: false,
            displayAsMessage: false, hasFailedMessages: summary.failed, forumTopicData: nil, topForumTopicItems: [],
            autoremoveTimeout: nil, storyState: nil, requiresPremiumForMessaging: false, displayAsTopicList: false, tags: [],
            customMessageListData: .init(commandPrefix: nil, searchQuery: nil, messageCount: nil, hideSeparator: false,
                hideDate: timestamp == 0, hidePeerStatus: true))
        let item = ChatListItem(presentationData: list.currentState.presentationData, context: context,
            chatListLocation: .chatList(groupId: .root), filterData: nil,
            index: .chatList(.init(pinningIndex: nil, messageIndex: message.index)), content: .peer(content),
            editing: false, hasActiveRevealControls: false, selected: false, header: nil, enabledContextActions: nil,
            hiddenOffset: false, interaction: interaction)
        let params = ListViewItemLayoutParams(width: width, leftInset: 0, rightInset: 0, availableHeight: 100)
        let (layout, apply) = node.asyncLayout()(item, params, false, false, false, false, false)
        let animate = node.contentSize != .zero && window != nil && !UIAccessibility.isReduceMotionEnabled
        node.contentSize = layout.contentSize
        node.insets = layout.insets
        node.setupItem(item: item, synchronousLoads: false)
        apply(false, animate)
        // The layout pass installs Telegram actions even for a non-interactive node.
        // Leave the service's button as the sole source of announcements and actions.
        node.view.accessibilityLabel = nil
        node.view.accessibilityValue = nil
        node.view.accessibilityCustomActions = nil
        node.avatarNode.isHidden = true
        node.updateIsHighlighted(transition: .immediate)
    }
}

/// Draw the same loading rows as Telegram while a service has no cached inbox.
final class WorkspaceChatListLoading: UIView {
    private let node = ChatListShimmerNode()
    private let update: (ChatListShimmerNode, CGSize) -> Void

    init(update: @escaping (ChatListShimmerNode, CGSize) -> Void) {
        self.update = update
        super.init(frame: .zero)
        addSubview(node.view)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !bounds.isEmpty else { return }
        node.frame = bounds
        update(node, bounds.size)
    }
}

import AccountContext
import AsyncDisplayKit
import Display
import SwiftUI
import TelegramCore
import TelegramPresentationData
import UIKit

/// Display-only chat items. Pai owns identity, history, delivery and actions. No message
/// or peer is stored in Postbox or sent through a Telegram account.
@available(iOS 16.0, *)
struct PaiChatItem: UIViewRepresentable {
    enum Content: Equatable {
        case day
        case text(String, incoming: Bool, sender: String?, place: PaiGroupItems.Place)
    }

    @EnvironmentObject private var look: PaiChatLookHolder
    let date: Date
    let content: Content

    func makeUIView(context: Context) -> ItemView { ItemView() }

    func updateUIView(_ view: ItemView, context: Context) {
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ItemView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0, let controller = look.controller else { return nil }
        return uiView.measure(content, date: date, width: width, controller: controller)
    }

    final class ItemView: UIView {
        private var current: (Content, Date, PresentationData, CGSize)?
        private let container = ASDisplayNode()
        private var node: ASDisplayNode?
        private weak var wallpaper: UIView?
        private var scrollObservation: NSKeyValueObservation?

        override init(frame: CGRect) {
            super.init(frame: frame)
            // Telegram's list and its items each carry a half turn.
            container.transform = CATransform3DMakeRotation(.pi, 0, 0, 1)
            addSubview(container.view)
        }

        required init?(coder: NSCoder) { fatalError() }

        func measure(_ content: Content, date: Date, width: CGFloat, controller: PaiConversationController) -> CGSize {
            let data = controller.presentationData
            if let (old, time, presentation, size) = current,
               old == content, date == time, data === presentation, size.width == width {
                return size
            }
            let context = controller.context
            wallpaper = controller.wallpaperNode?.view
            let timestamp = Self.timestamp(for: date, dayHeader: content == .day)
            node?.removeFromSupernode()
            (node as? ListViewItemNode)?.extractedBackgroundNode?.removeFromSupernode()
            let size: CGSize
            switch content {
            case .day:
                let header = context.sharedContext.makeChatMessageDateHeaderItem(
                    context: context, timestamp: timestamp, theme: data.theme, strings: data.strings,
                    wallpaper: data.chatWallpaper, fontSize: data.chatFontSize, chatBubbleCorners: data.chatBubbleCorners,
                    dateTimeFormat: data.dateTimeFormat, nameOrder: data.nameDisplayOrder)
                node = header.node(synchronousLoad: true)
                size = CGSize(width: width, height: header.height)
            case let .text(text, incoming, sender, place):
                // Use the local group namespace so Telegram reserves its avatar column and
                // lays out the author's name only on the first bubble of a run.
                let peerId = sender == nil ? paiGroupPeerId : EnginePeer.Id(namespace: Namespaces.Peer.WhatsAppGroup, id: ._internalFromInt64Value(0))
                var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
                let author = sender.map { name in
                    TelegramUser(id: paiAgentPeerId(slug: name), accessHash: nil, firstName: name, lastName: nil,
                        username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [],
                        emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                        profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                }
                if let author { peers[author.id] = author }
                let message = EngineRawMessage(stableId: 1, stableVersion: 0,
                    id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Box, id: 1),
                    globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                    timestamp: timestamp, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [],
                    localTags: [], customTags: [], forwardInfo: nil, author: author, text: text,
                    attributes: [], media: [], peers: peers, associatedMessages: EngineSimpleDictionary(),
                    associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                let item = context.sharedContext.makeChatMessagePreviewItem(
                    context: context, messages: [message], theme: data.theme, strings: data.strings,
                    wallpaper: data.chatWallpaper, fontSize: data.chatFontSize, chatBubbleCorners: data.chatBubbleCorners,
                    dateTimeFormat: data.dateTimeFormat, nameOrder: data.nameDisplayOrder,
                    forcedResourceStatus: nil, tapMessage: nil, clickThroughMessage: nil,
                    backgroundNode: controller.wallpaperNode, availableReactions: nil, accountPeer: nil,
                    isCentered: false, isPreview: false, isStandalone: false, rank: nil, rankRole: nil)
                let params = ListViewItemLayoutParams(width: width, leftInset: 0, rightInset: 0, availableHeight: wallpaper?.bounds.height ?? 0)
                // Pai already computed same-author neighbours. The rotated list sees the newer one first.
                item.nodeConfiguredForParams(async: { $0() }, params: params, synchronousLoads: true,
                    previousItem: place.last ? nil : item, nextItem: place.first ? nil : item
                ) { node, apply in
                    self.node = node
                    apply().1(ListViewItemApply(isOnScreen: true))
                }
                size = CGSize(width: width, height: node?.frame.height ?? 0)
            }
            if let background = (node as? ListViewItemNode)?.extractedBackgroundNode {
                container.addSubnode(background)
            }
            if let node { container.addSubnode(node) }
            current = (content, date, data, size)
            setNeedsLayout()
            return size
        }

        static func timestamp(for date: Date, dayHeader: Bool) -> Int32 {
            // Telegram rounds using the current GMT offset. Noon stays on the right
            // local day when the message and today have different daylight saving offsets.
            let value = dayHeader ? Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date : date
            return Int32(max(0, min(Double(Int32.max - 86400), value.timeIntervalSince1970)))
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            scrollObservation = nil
            guard window != nil else { return }
            var parent = superview
            while let view = parent {
                if let scroll = view as? UIScrollView {
                    scrollObservation = scroll.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                        self?.updateWallpaperPosition()
                    }
                    break
                }
                parent = view.superview
            }
        }

        private func updateWallpaperPosition() {
            guard let message = node as? ListViewItemNode, let wallpaper, wallpaper.window != nil,
                  window === wallpaper.window, !wallpaper.bounds.isEmpty else { return }
            var rect = convert(bounds, to: wallpaper)
            rect.origin.y = wallpaper.bounds.height - rect.maxY
            message.updateAbsoluteRect(rect, within: wallpaper.bounds.size)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            container.frame = bounds
            if let message = node as? ListViewItemNode {
                message.updateFrame(bounds, within: bounds.size)
                updateWallpaperPosition()
            } else if let header = node as? ListViewItemHeaderNode {
                header.frame = bounds
                header.updateLayout(size: bounds.size, leftInset: 0, rightInset: 0, transition: .immediate)
            }
        }
    }
}

@available(iOS 16.0, *)
struct PaiTextMessage: View {
    @EnvironmentObject private var look: PaiChatLookHolder
    let text: String
    let incoming: Bool
    var sender: String? = nil
    let date: Date
    let place: PaiGroupItems.Place
    let reply: () -> Void

    static func isPlain(_ text: String) -> Bool {
        text.rangeOfCharacter(from: CharacterSet(charactersIn: "\n*`_~[]<>|#")) == nil &&
            !text.contains("://") && !text.hasPrefix("- ") && !text.hasPrefix("+ ") &&
            PaiPill.matches(text: text).isEmpty
    }

    var body: some View {
        let item = PaiChatItem(date: date, content: .text(text, incoming: incoming, sender: sender, place: place))
        item.contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: sender.map { $0 + ", " + text } ?? text))
            .accessibilityValue(Text(date, style: .time))
            .modifier(PaiBubbleMenu(text: text, reply: reply, preview: item.environmentObject(look), selectText: {
                guard let controller = look.controller, let navigation = controller.navigationController as? NavigationController else { return }
                let selection = PaiHostedController(context: controller.context,
                    navigationBar: NavigationBarPresentationData(presentationData: controller.presentationData, style: .glass))
                selection.navigationPresentation = .default
                selection.navigationItem.title = "Select Text"
                selection.host(SelectableMessage(text: text))
                navigation.pushViewController(selection)
            }))
    }
}

@available(iOS 16.0, *)
private struct SelectableMessage: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.isEditable = false
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 40, right: 12)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}

import AccountContext
import Combine
import Display
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

/// Only resolve the destination here. Telegram owns the controller, history, input, and actions.
final class DeskTelegramNavigation: ObservableObject {
    private let context: AccountContext
    private weak var navigation: NavigationController?
    private weak var presenter: ViewController?
    private let lookup = MetaDisposable()
    @Published var error: String?
    @Published private(set) var pending: String?

    init(context: AccountContext, navigation: NavigationController, presenter: ViewController? = nil) {
        self.presenter = presenter
        self.context = context
        self.navigation = navigation
    }

    deinit { lookup.dispose() }

    func cancel() {
        lookup.set(nil)
        pending = nil
        error = nil
    }

    private func resolve(_ id: PeerId, target: DeskTelegramTarget) -> Signal<EnginePeer?, NoError> {
        let engine = context.engine
        return engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id))
        |> mapToSignal { peer -> Signal<EnginePeer?, NoError> in
            if let peer { return .single(peer) }
            if let username = target.username {
                return engine.peers.resolvePeerByName(name: username, referrer: nil)
                |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                    if case let .result(peer) = result { return .single(peer) }
                    return .complete()
                }
            }
            if id.namespace == Namespaces.Peer.CloudChannel {
                return engine.peers.findChannelById(channelId: id.id._internalGetInt64Value())
            }
            return .single(nil)
        }
    }

    func open(_ target: DeskTelegramTarget?, key: String, reply: Bool, event: String? = nil) {
        cancel()
        let unavailable = "This chat couldn’t be found in Telegram. Check the active account and try again."
        guard let navigation, let target, let number = target.peerNumber, let kind = target.kind,
              event == nil || (target.id == event && target.messageNumber != nil) else {
            error = unavailable
            return
        }
        let namespace: PeerId.Namespace
        switch kind {
        case .user: namespace = Namespaces.Peer.CloudUser
        case .group: namespace = Namespaces.Peer.CloudGroup
        case .channel: namespace = Namespaces.Peer.CloudChannel
        }
        let id = PeerId(namespace: namespace, id: ._internalFromInt64Value(number))
        guard !id.isBridged, !id.isPaiGroup else { error = unavailable; return }
        guard let top = navigation.topViewController else { return }
        let chats = (top as? TabBarController)?.currentController as? ChatListController
        guard top === presenter || chats != nil else { return }
        let context = self.context
        pending = key
        let destination = context.sharedContext.activeAccountsWithInfo
        |> take(1)
        |> mapToSignal { [weak self] info -> Signal<(Bool, EnginePeer?), NoError> in
            guard let self, info.primary == context.account.id, let account = info.accounts.first(where: { $0.account.id == context.account.id }),
                  target.matchesAccount(number: context.account.peerId.id._internalGetInt64Value(),
                                        username: account.peer.addressName, accountCount: info.accounts.count) else {
                return .single((false, nil))
            }
            return self.resolve(id, target: target) |> map { (true, $0) }
        }
        lookup.set((destination
        |> timeout(6.0, queue: .mainQueue(), alternate: .single((true, nil)))
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self, weak navigation, weak top, weak chats] matches, peer in
            guard let self else { return }
            self.pending = nil
            guard let navigation, let top, navigation.topViewController === top else { return }
            if top !== self.presenter {
                guard let chats, (top as? TabBarController)?.currentController === chats else { return }
            }
            guard matches else {
                self.error = "Switch to the Telegram account connected to Messages to open this chat."
                return
            }
            guard let peer, peer.id == id else { self.error = unavailable; return }
            let location: NavigateToChatControllerParams.Location
            if case let .channel(channel) = peer, channel.flags.contains(.isForum),
               let thread = target.topicNumber ?? (reply || event != nil ? 1 : nil) {
                location = .replyThread(ChatReplyThreadMessage(
                    peerId: id, threadId: thread, channelMessageId: nil, isChannelPost: false,
                    isForumPost: true, isMonoforumPost: false, maxMessage: nil,
                    maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0,
                    initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false
                ))
            } else {
                location = .peer(peer)
            }
            let subject: ChatControllerSubject? = reply || event != nil ? target.messageNumber.map { number in
                .message(id: .id(MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: number)),
                         highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: reply)
            } : nil
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                navigationController: navigation, context: context, chatLocation: location,
                subject: subject, activateInput: reply ? .text : nil
            ))
        }))
    }
}

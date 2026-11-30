import AccountContext
import Display
import Foundation
import SwiftSignalKit
import SwiftUI
import TelegramCore
import UIKit

/// The group chat with every agent, where the pai bot's chat used to be: pushed from the chat list's Pai row, an
/// agent's profile, Decisions, a widget link or a push.
public enum PaiGroupChat {
    /// Whether the group chat is on screen: its pushes show no banner then (`AppDelegate`). Main thread only.
    public fileprivate(set) static var isVisible = false

    /// Pushes the group chat, filtered to `agent` when given, scrolled to a message or to an ask's card. Main thread only.
    @available(iOS 16.0, *)
    public static func open(context: AccountContext, navigationController: NavigationController, agent: String? = nil, message: Int? = nil, ask: Int? = nil) {
        MainActor.assumeIsolated {
            PaiHost.store.start()
            let controller = PaiGroupChatController(context: context, agent: agent, focus: message.map { .message($0) } ?? ask.map { .ask($0) })
            navigationController.pushViewController(controller)
        }
    }
}

/// The row the group chat opens onto.
enum PaiGroupFocus: Equatable {
    case message(Int)
    case ask(Int)
}

@available(iOS 16.0, *)
final class PaiGroupChatController: PaiHostedController {
    @MainActor
    init(context: AccountContext, agent: String?, focus: PaiGroupFocus?) {
        super.init(context: context)
        self.navigationPresentation = .default
        let back: () -> Void = { [weak self] in
            _ = (self?.navigationController as? NavigationController)?.popViewController(animated: true)
        }
        let profile: (String) -> Void = { [weak self] slug in self?.openProfile(slug) }
        self.host(PaiSignInGate(close: back) {
            PaiGroupChatView(store: PaiHost.store, agent: agent, focus: focus, back: back, openProfile: profile)
        })
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        PaiGroupChat.isVisible = true
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        PaiGroupChat.isVisible = false
    }

    /// An agent's face opens its native profile (its peer, `PaiAgentPeers`).
    private func openProfile(_ slug: String) {
        let context = self.context
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: PaiAgentList.peerId(slug: slug)))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let self, let peer, let controller = context.sharedContext.makePeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .generic, avatarInitiallyExpanded: false, fromChat: false, requestsContext: nil) else {
                return
            }
            (self.navigationController as? NavigationController)?.pushViewController(controller)
        })
    }
}

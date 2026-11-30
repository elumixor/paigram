import AccountContext
import Display
import Foundation
import Postbox
import SwiftSignalKit
import SwiftUI
import TelegramCore
import UIKit

/// The group chat with every agent: pushed from the chat list's Pai row, an agent's profile, a widget link or a push.
public enum PaiGroupChat {
    /// The group chat on screen, asked whether it shows an agent's rows. Main thread only.
    fileprivate static var onScreen: ((String) -> Bool)?

    /// Whether the group chat is on screen showing this agent's rows: its pushes show no banner then (`AppDelegate`).
    /// Main thread only.
    public static func shows(agent: String) -> Bool {
        onScreen?(agent) ?? false
    }

    /// Opens the group chat, filtered to `agent` when given, scrolled to `message` when given: the one on top takes
    /// them, else a new one is pushed. Main thread only.
    @available(iOS 16.0, *)
    public static func open(context: AccountContext, navigationController: NavigationController, agent: String? = nil, message: Int? = nil) {
        MainActor.assumeIsolated {
            PaiHost.store.start()
            if let top = navigationController.topViewController as? PaiGroupChatController {
                top.chat.open(agent: agent, message: message)
            } else {
                navigationController.pushViewController(PaiGroupChatController(context: context, agent: agent, message: message))
            }
        }
    }
}

@available(iOS 16.0, *)
final class PaiGroupChatController: PaiHostedController {
    let chat: PaiGroupStore
    private let me = PaiMe()
    private let faceDisposable = MetaDisposable()

    @MainActor
    init(context: AccountContext, agent: String?, message: Int?) {
        let chat = PaiGroupStore(store: PaiHost.store, agent: agent, message: message)
        self.chat = chat
        super.init(context: context)
        self.navigationPresentation = .default
        let back: () -> Void = { [weak self] in
            _ = (self?.navigationController as? NavigationController)?.popViewController(animated: true)
        }
        let profile: (String) -> Void = { [weak self] slug in self?.openProfile(slug) }
        let change: (String) -> Void = { [weak self] hash in self?.openChange(hash) }
        let me = self.me
        self.host(PaiSignInGate(close: back) {
            PaiGroupChatView(store: PaiHost.store, chat: chat, back: back, openProfile: profile, openChange: change)
                .environmentObject(me)
        })
        self.faceDisposable.set((PaiMe.face(context: context) |> deliverOnMainQueue).startStrict(next: { [weak me] name, image in
            me?.name = name
            me?.image = image
        }))
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        faceDisposable.dispose()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let chat = self.chat
        PaiGroupChat.onScreen = { agent in MainActor.assumeIsolated { chat.shows(agent: agent) } }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        PaiGroupChat.onScreen = nil
    }

    /// A change card's Review opens the whole change, approved there with the passkey.
    private func openChange(_ hash: String) {
        (navigationController as? NavigationController)?.pushViewController(paiChangeController(context: context, hash: hash))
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

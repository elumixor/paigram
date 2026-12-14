import AccountContext
import Display
import Foundation
import Postbox
import SwiftSignalKit
import SwiftUI
import TelegramCore
import UIKit
import WallpaperBackgroundNode

/// The group chat with every agent: pushed from the chat list's Pai row, an agent's profile, a widget, a push or a pai
/// link. One per navigation stack.
public enum PaiGroupChat {
    /// The group chat on screen, asked whether it shows an agent's rows. Main thread only.
    fileprivate static var onScreen: ((String) -> Bool)?

    /// Whether the group chat is on screen showing this agent's rows: its pushes show no banner then (`AppDelegate`).
    /// Main thread only.
    public static func shows(agent: String) -> Bool {
        onScreen?(agent) ?? false
    }

    /// Opens the group chat showing `agents` when given, scrolled to `spot` (a message, a card) when given. A group chat already in the
    /// stack (under a profile or a change it opened) is popped back to and takes them; only without one is a new one
    /// pushed. Main thread only.
    @available(iOS 16.0, *)
    public static func open(context: AccountContext, navigationController: NavigationController, agents: [String] = [], spot: PaiLink.Spot? = nil) {
        MainActor.assumeIsolated {
            PaiHost.store.start()
            if let existing = navigationController.viewControllers.lazy.compactMap({ $0 as? PaiGroupChatController }).last {
                if navigationController.topViewController !== existing {
                    navigationController.popToViewController(existing, animated: true)
                }
                existing.chat.open(agents: agents, spot: spot)
            } else {
                navigationController.pushViewController(PaiGroupChatController(context: context, agents: agents, spot: spot))
            }
        }
    }
}

/// The group chat's screen over Telegram's own chat wallpaper (`WallpaperBackgroundNode`, the user's current one), its
/// SwiftUI parts drawn in his theme (`PaiChatLook`).
@available(iOS 16.0, *)
final class PaiGroupChatController: PaiHostedController {
    let chat: PaiGroupStore
    private let look: PaiChatLookHolder
    private var wallpaperNode: WallpaperBackgroundNode?

    @MainActor
    init(context: AccountContext, agents: [String], spot: PaiLink.Spot?) {
        let chat = PaiGroupStore(store: PaiHost.store, agents: agents, spot: spot)
        self.chat = chat
        self.look = PaiChatLookHolder(PaiChatLook(presentationData: context.sharedContext.currentPresentationData.with { $0 }))
        super.init(context: context)
        self.navigationPresentation = .default
        let back: () -> Void = { [weak self] in
            _ = (self?.navigationController as? NavigationController)?.popViewController(animated: true)
        }
        let profile: (String) -> Void = { [weak self] slug in self?.openProfile(slug) }
        let change: (String) -> Void = { [weak self] hash in self?.openChange(hash) }
        let approvals: () -> Void = { [weak self] in
            guard let self, let navigation = self.navigationController as? NavigationController else { return }
            PaiApprovals.open(context: self.context, navigationController: navigation)
        }
        let look = self.look
        self.host(PaiSignInGate(close: back) {
            PaiLookedChat(look: look) {
                PaiGroupChatView(store: PaiHost.store, chat: chat, back: back, openProfile: profile, openChange: change, openApprovals: approvals)
            }
        }, placesOverKeyboard: true)
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var hostedBackground: UIColor { .clear }

    override func presentationDataDidChange() {
        look.look = PaiChatLook(presentationData: presentationData)
        wallpaperNode?.update(wallpaper: presentationData.chatWallpaper, animated: true)
        wallpaperNode?.updateBubbleTheme(bubbleTheme: presentationData.theme, bubbleCorners: presentationData.chatBubbleCorners)
    }

    override func loadDisplayNode() {
        super.loadDisplayNode()
        let wallpaperNode = createWallpaperBackgroundNode(context: context, forChatDisplay: true)
        wallpaperNode.update(wallpaper: presentationData.chatWallpaper, animated: false)
        wallpaperNode.updateBubbleTheme(bubbleTheme: presentationData.theme, bubbleCorners: presentationData.chatBubbleCorners)
        displayNode.insertSubnode(wallpaperNode, at: 0)
        self.wallpaperNode = wallpaperNode
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        guard let wallpaperNode else { return }
        transition.updateFrame(node: wallpaperNode, frame: CGRect(origin: .zero, size: layout.size))
        wallpaperNode.updateLayout(size: layout.size, displayMode: .aspectFill, transition: transition)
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

/// The chat with his current look handed down (`\.paiLook`), redrawn when it changes.
@available(iOS 16.0, *)
private struct PaiLookedChat<Content: View>: View {
    @ObservedObject var look: PaiChatLookHolder
    @ViewBuilder let content: Content

    var body: some View {
        content.environment(\.paiLook, look.look)
    }
}

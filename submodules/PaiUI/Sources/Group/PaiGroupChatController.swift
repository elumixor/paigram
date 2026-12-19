import AccountContext
import ChatTitleView
import class Combine.AnyCancellable
import Display
import Foundation
import Postbox
import SwiftSignalKit
import SwiftUI
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import UIKit
import UIKitRuntimeUtils
import WallpaperBackgroundNode

/// The group chat with every agent: pushed from Agents, an agent's profile, a widget, a push or a pai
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
    /// stack (under a profile it opened) is popped back to and takes them; only without one is a new one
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

/// Shared by service histories and team chats so both follow live wallpaper and theme changes.
@available(iOS 16.0, *)
class PaiConversationController: PaiHostedController {
    let look: PaiChatLookHolder
    private(set) var wallpaperNode: WallpaperBackgroundNode?
    private let chatTitle = ChatNavigationBarTitleView(frame: .zero)
    private let accessory = PaiChatAccessory()
    private let badge = MetaDisposable()

    private static func bar(_ data: PresentationData) -> NavigationBarPresentationData {
        NavigationBarPresentationData(presentationData: data, hideBackground: false, hideBadge: false, style: .glass, edgeEffectColor: .clear)
    }

    init(context: AccountContext) {
        let data = context.sharedContext.currentPresentationData.with { $0 }
        look = PaiChatLookHolder(PaiChatLook(presentationData: data))
        super.init(context: context, navigationBar: Self.bar(data))
        navigationPresentation = .default
        look.controller = self
        NotificationCenter.default.addObserver(self, selector: #selector(authChanged), name: PaiAuth.didChange, object: nil)
        authChanged()
        navigationItem.titleView = chatTitle
        navigationItem.rightBarButtonItem = UIBarButtonItem(customDisplayNode: accessory)
        badge.set((renderedTotalUnreadCount(accountManager: context.sharedContext.accountManager, engine: context.engine)
        |> deliverOnMainQueue).start(next: { [weak self] count, _ in
            self?.navigationItem.badge = count > 0 ? String(count) : ""
        }))
    }

    deinit { badge.dispose() }

    /// Give a cold history a short head start before Telegram begins its push.
    /// A slow or offline service must never block navigation.
    func waitForFirstPage() {
        ready.set(.single(true) |> delay(0.2, queue: .mainQueue()))
    }

    func firstPageReady() {
        ready.set(.single(true))
    }

    @objc private func authChanged() {
        // The signed-out gate supplies its own navigation and back button.
        setDisplayNavigationBar(PaiAuth.isSignedIn)
    }

    func updateHeader(title: String, subtitle: String, tap: (() -> Void)?, options: (label: String, action: () -> Void)?, actions: AnyView) {
        chatTitle.isAccessibilityElement = true
        chatTitle.accessibilityLabel = title
        chatTitle.accessibilityValue = subtitle
        chatTitle.accessibilityTraits = tap == nil ? .header : [.button, .header]
        navigationItem.rightBarButtonItem?.accessibilityLabel = options?.label
        // The glass bar can group its side buttons. Keep both actions available on the heading.
        var shortcuts = [UIAccessibilityCustomAction(name: presentationData.strings.Common_Back) { [weak self] _ in
            self?.navigationBar?.backPressed()
            return true
        }]
        if let options {
            shortcuts.append(UIAccessibilityCustomAction(name: options.label) { _ in
                options.action()
                return true
            })
        }
        chatTitle.accessibilityCustomActions = shortcuts
        chatTitle.tapAction = tap
        let data = presentationData
        _ = chatTitle.update(context: context, theme: data.theme, preferClearGlass: false,
            wallpaper: data.chatWallpaper, strings: data.strings, dateTimeFormat: data.dateTimeFormat,
            nameDisplayOrder: data.nameDisplayOrder,
            content: .custom(title: [.init(id: 0, content: .text(title))], subtitle: subtitle, isEnabled: tap != nil),
            transition: .immediate)
        accessory.update(actions, dark: data.theme.overallDarkAppearance)
    }

    required init(coder: NSCoder) { fatalError() }

    override var hostedBackground: UIColor { .clear }

    override func presentationDataDidChange() {
        navigationBar?.updatePresentationData(Self.bar(presentationData), transition: .immediate)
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

}

/// The group chat's screen over Telegram's own chat wallpaper (`WallpaperBackgroundNode`, the user's current one), its
/// SwiftUI parts drawn in his theme (`PaiChatLook`).
@available(iOS 16.0, *)
final class PaiGroupChatController: PaiConversationController {
    let chat: PaiGroupStore
    private var firstPage: AnyCancellable?

    @MainActor
    init(context: AccountContext, agents: [String], spot: PaiLink.Spot?) {
        let chat = PaiGroupStore(store: PaiHost.store, agents: agents, spot: spot)
        self.chat = chat
        super.init(context: context)
        if chat.rows.isEmpty && chat.pending.isEmpty {
            waitForFirstPage()
            firstPage = chat.$rows.first(where: { !$0.isEmpty }).sink { [weak self] _ in
                // Published sends from willSet. Wait for the rows and their timeline to agree.
                DispatchQueue.main.async { [weak self] in self?.firstPageReady() }
            }
        }
        let back: () -> Void = { [weak self] in
            _ = (self?.navigationController as? NavigationController)?.popViewController(animated: true)
        }
        let profile: (String) -> Void = { [weak self] slug in self?.openProfile(slug) }
        let approvals: () -> Void = { [weak self] in
            guard let self, let navigation = self.navigationController as? NavigationController else { return }
            PaiApprovals.open(context: self.context, navigationController: navigation)
        }
        let look = self.look
        self.host(PaiSignInGate(close: back) {
            PaiLookedChat(look: look) {
                PaiGroupChatView(store: PaiHost.store, chat: chat, team: agents.isEmpty, openProfile: profile, openApprovals: approvals)
            }
        }, placesOverKeyboard: true)
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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
struct PaiLookedChat<Content: View>: View {
    @ObservedObject var look: PaiChatLookHolder
    @ViewBuilder let content: Content

    var body: some View {
        content.environment(\.paiLook, look.look).environmentObject(look)
    }
}

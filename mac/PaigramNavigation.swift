import AppKit
import Combine
import SwiftSignalKit
import SwiftUI
import TGUIKit

func pgWelcomeView(window: NSWindow, connect: @escaping () -> Void) -> NSView {
    (window as? AppWindow)?.controlsHeight = PGTopBarLayout.height
    let service = PGService(account: "standalone", window: window)
    let view = NSHostingView(rootView: PGWelcome(service: service, palette: pgPalette(), nativeTelegram: connect))
    view.sizingOptions = []
    return view
}

func pgFocusFolderSearch(in view: NSView?) {
    guard let view = view as? NSHostingView<PGWelcome>, !view.isHiddenOrHasHiddenAncestor,
          view.rootView.service.signedIn else { return }
    view.rootView.focusFolderSearch.send()
}

/// Account-owned source of immutable snapshots for Telegram's list preparation queue.
final class PGNavigation {
    weak var topBar: PGTopBar?
    let service: PGService
    private weak var context: AccountContext?
    let folders = ValuePromise(PGFolderData(), ignoreRepeated: true)
    private var observation: AnyCancellable?
    private var polling: Task<Void, Never>?
    private var generation: UUID?

    init(_ context: AccountContext) {
        self.context = context
        service = PGService(account: String(context.peerId.toInt64()), window: context.window)
        service.onDisconnect = { [weak self] in self?.closeDetail() }
        observation = service.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.publish() }
        publish()
    }

    deinit { polling?.cancel() }

    private func publish() {
        folders.set(service.folderData)
        let active = service.signedIn ? service.generation : nil
        guard active != generation else { return }
        generation = active
        polling?.cancel()
        guard active != nil else { return }
        polling = Task { @MainActor [weak service] in
            var initial = true
            while !Task.isCancelled {
                await service?.refreshFolders(initial: initial)
                initial = false
                do { try await Task.sleep(nanoseconds: 45_000_000_000) } catch { break }
            }
        }
    }

    func closeDetail() {
        guard let context else { return }
        let root = context.bindings.rootNavigation()
        if root.controller is PGDetailController { root.close(animated: context.layout == .single) }
        service.selection = nil
    }

    func show(_ destination: PGDestination) {
        if case let .connection(space) = destination {
            NSWorkspace.shared.open(space.accountsURL)
            return
        }
        guard let context else { return }
        let root = context.bindings.rootNavigation()
        let previous = root.controller as? PGDetailController
        if previous?.destination.id == destination.id { return }
        let detail = PGDetailController(context, service: service, destination: destination)
        service.selection = destination.id
        root.push(detail, context.layout == .single)
    }

    func loadBox(_ folder: PGSpace) {
        Task { @MainActor [weak service] in await service?.loadBox(folder) }
    }

    func open(_ row: PGConversation) {
        service.markRead(row)
        show(row.destination)
    }

    func menu(_ folder: PGSpace) -> [ContextMenuItem] {
        let prefs = service.preferences
        var entries = [ContextMenuItem]()
        if folder == .all {
            for source in PGSpace.sources {
                entries.append(ContextMenuItem(source.title, handler: { [weak self] in
                    self?.service.configure { $0.toggleSource(source) }
                }, state: prefs.excluded.contains(source) ? .off : .on))
            }
            entries.append(ContextSeparatorItem())
            entries.append(ContextMenuItem("Exclude Muted", handler: { [weak self] in
                self?.service.configure { $0.hideMuted.toggle() }
            }, state: prefs.hideMuted ? .on : .off))
            entries.append(ContextMenuItem("Unread Only", handler: { [weak self] in
                self?.service.configure { $0.unreadOnly.toggle() }
            }, state: prefs.unreadOnly ? .on : .off))
            entries.append(ContextSeparatorItem())
        } else if folder != .telegram && PGSpace.sources.contains(folder) {
            entries.append(ContextMenuItem(prefs.excluded.contains(folder) ? "Include in All Chats" : "Exclude from All Chats", handler: { [weak self] in
                self?.service.configure { $0.toggleSource(folder) }
            }))
        }
        if PGSpace.channels.contains(folder) {
            entries.append(ContextMenuItem("Unread Only", handler: { [weak self] in
                self?.service.configure { $0.toggleUnread(folder) }
            }, state: prefs.filtersUnread(folder) ? .on : .off))
            let read = ContextMenuItem("Mark All as Read", handler: { [weak self] in
                self?.service.markAllRead(folder)
            })
            read.isEnabled = service.folderData.visible(folder).contains { $0.unread > 0 }
            entries.append(read)
            entries.append(ContextSeparatorItem())
            entries.append(ContextMenuItem("Manage Accounts", handler: {
                NSWorkspace.shared.open(folder.accountsURL)
            }))
        }
        entries.append(ContextMenuItem(service.signedIn ? "Pai Controls" : "Connect Pai", handler: { [weak self] in self?.show(.controls) }))
        if service.signedIn {
            entries.append(ContextMenuItem("Refresh", handler: { [weak self] in
                Task { @MainActor in await self?.service.refreshFolders(initial: false) }
            }))
        }
        return entries
    }
}

extension PGConversation {
    func avatarSignal(service: PGService, size: NSSize) -> Signal<(CGImage?, Bool), NoError> {
        if case .connection = destination {
            let icon = source.folderIcon(.white).precomposed()
            let type = EmptyAvatartType.icon(colors: theme.colors.peerColors(5), icon: icon, iconSize: NSMakeSize(24, 24), cornerRadius: nil)
            return generateEmptyPhoto(size, type: type, bubble: false) |> map { ($0, false) }
        }
        func render(_ image: NSImage?) -> CGImage? {
            guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            return generateImage(size, contextGenerator: { size, ctx in
                let rect = CGRect(origin: .zero, size: size)
                ctx.clear(rect)
                ctx.addEllipse(in: rect)
                ctx.clip()
                let side = min(cg.width, cg.height)
                let crop = CGRect(x: (cg.width-side)/2, y: (cg.height-side)/2, width: side, height: side)
                ctx.draw(cg.cropping(to: crop) ?? cg, in: rect)
            })
        }
        if let avatar = render(service.cachedPortrait(for: destination)) {
            return .single((avatar, false))
        }
        let letters = destination.title.split(separator: " ").prefix(2).map { String($0.prefix(1)).uppercased() }
        let seed = id.utf8.reduce(0) { ($0 + Int($1)) % 7 }
        let fallback = generateEmptyPhoto(size, type: .peer(colors: theme.colors.peerColors(seed), letter: letters, font: .avatar(18), cornerRadius: nil), bubble: false)
            |> map { ($0, false) }
        let portrait = Signal<(CGImage?, Bool), NoError> { subscriber in
            let task = Task { @MainActor in
                let image = await service.portrait(for: self.destination)
                if !Task.isCancelled, let avatar = render(image) {
                    subscriber.putNext((avatar, false))
                }
                subscriber.putCompletion()
            }
            return ActionDisposable { task.cancel() }
        }
        return fallback |> then(portrait)
    }
}

struct PGWallpaper: NSViewRepresentable {
    func makeNSView(context: Context) -> BackgroundView { BackgroundView(frame: .zero) }
    func updateNSView(_ view: BackgroundView, context: Context) { view.backgroundMode = theme.backgroundMode }
}

/// Use the same stretchable masks, borders and theme gradients as ChatRowView.
struct PGNativeBubble: NSViewRepresentable {
    let incoming: Bool
    let tail: Bool
    final class Container: NSView {
        let backdrop = ChatMessageBubbleBackdrop()
        override func layout() {
            super.layout()
            backdrop.frame = bounds
            backdrop.update(rect: bounds, within: bounds.size, transition: .immediate)
        }
    }

    func makeNSView(context: Context) -> Container {
        let view = Container(frame: .zero)
        view.addSubview(view.backdrop)
        return view
    }

    func updateNSView(_ view: Container, context: Context) {
        let icons = theme.icons
        if incoming {
            view.backdrop.setType(image: tail ? icons.chatBubble_none_incoming_withInset : icons.chatBubble_both_incoming_withInset,
                                  border: tail ? icons.chatBubbleBorder_none_incoming_withInset : icons.chatBubbleBorder_both_incoming_withInset,
                                  background: icons.chatGradientBubble_incoming)
        } else {
            let border = tail ? icons.chatBubbleBorder_none_outgoing_withInset : icons.chatBubbleBorder_both_outgoing_withInset
            view.backdrop.setType(image: tail ? icons.chatBubble_none_outgoing_withInset : icons.chatBubble_both_outgoing_withInset,
                                  border: theme.colors.bubbleBackground_outgoing.count > 1 ? nil : border,
                                  background: icons.chatGradientBubble_outgoing)
        }
        view.needsLayout = true
    }
}

/// Register once per timeline with the same trackpad dispatcher as ChatController.
struct PGReplySwipe: NSViewRepresentable {
    let hovered: PGHistory.Message?
    let reply: ((PGHistory.Message) -> Void)?
    let begin: (PGHistory.Message) -> Void
    let move: (CGFloat, Bool) -> Void

    final class Registration: NSView {
        var callbacks: PGReplySwipe?
        private weak var scroll: NSScrollView?
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let scroll { (window as? AppWindow)?.removeAllHandlers(for: scroll) }
            super.viewWillMove(toWindow: newWindow)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window = window as? AppWindow, let scroll = enclosingScrollView else { return }
            self.scroll = scroll
            // Selectable SwiftUI text otherwise replaces the message menu with macOS editing commands.
            window.set(mouseHandler: { [weak self, weak scroll] event in
                guard let scroll, scroll.visibleRect.contains(scroll.convert(event.locationInWindow, from: nil)),
                      let callbacks = self?.callbacks, let message = callbacks.hovered else { return .rejected }
                let menu = ContextMenu()
                if let reply = callbacks.reply {
                    menu.addItem(ContextMenuItem(strings().messageContextReply1, handler: {
                        reply(message)
                    }, itemImage: MenuAnimation.menu_reply.value))
                }
                menu.addItem(ContextMenuItem(strings().chatContextCopyText, handler: {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message.text, forType: .string)
                }, itemImage: MenuAnimation.menu_copy.value))
                AppMenu.show(menu: menu, event: event, for: scroll)
                return .invoked
            }, with: scroll, for: .rightMouseDown, priority: .high)
            window.add(swipe: { [weak self] direction, active in
                guard case let .right(state) = direction, let callbacks = self?.callbacks else { return .failed }
                switch state {
                case let .start(controller):
                    guard callbacks.reply != nil, let hovered = callbacks.hovered else { return .failed }
                    callbacks.begin(hovered)
                    return .success(controller)
                case let .swiping(delta, _):
                    callbacks.move(delta, false)
                case .success, .failed:
                    let cancelled = !active || NSApp.currentEvent?.phase == .cancelled
                    callbacks.move(cancelled ? 0 : state.delta, true)
                }
                return .nothing
            }, with: scroll, identifier: "pg-reply-\(ObjectIdentifier(self))")
        }
    }

    func makeNSView(context: Context) -> Registration { Registration(frame: .zero) }
    func updateNSView(_ view: Registration, context: Context) { view.callbacks = self }
}

private func pgPalette() -> PGPalette {
    let c = theme.colors
    func icon(_ image: CGImage) -> Image { Image(nsImage: NSImage(cgImage: image, size: image.backingSize)) }
    return PGPalette(background: Color(nsColor: c.background), text: Color(nsColor: c.text),
        secondary: Color(nsColor: c.grayText), line: Color(nsColor: c.border),
        input: Color(nsColor: c.grayBackground), accent: Color(nsColor: c.accent),
        selected: Color(nsColor: c.accentSelect), selectedText: Color(nsColor: c.underSelectedColor),
        incoming: Color(nsColor: c.bubbleBackground_incoming),
        outgoing: Color(nsColor: c.bubbleBackground_outgoing.first ?? c.accent),
        inText: Color(nsColor: c.textBubble_incoming), outText: Color(nsColor: c.textBubble_outgoing),
        inLink: Color(nsColor: c.linkBubble_incoming), outLink: Color(nsColor: c.linkBubble_outgoing), dark: c.isDark,
        fontSize: theme.fontSize, serviceFill: Color(nsColor: theme.chatServiceItemColor),
        serviceText: Color(nsColor: theme.chatServiceItemTextColor),
        inTime: Color(nsColor: theme.chat.grayText(true, true)), outTime: Color(nsColor: theme.chat.grayText(false, true)),
        attachIcon: icon(theme.icons.chatAttach), sendIcon: icon(theme.icons.chatSendMessage),
        replyIcon: icon(theme.icons.chat_action_reply_message), dismissIcon: icon(theme.icons.dismissAccessory))
}

class PGHostedController: TelegramViewController {
    private var host: NSHostingView<AnyView>?
    override var enableBack: Bool { true }
    func content() -> AnyView { AnyView(EmptyView()) }

    override func viewDidLoad() {
        super.viewDidLoad()
        let hosting = NSHostingView(rootView: content())
        hosting.sizingOptions = []
        hosting.frame = genericView.bounds
        // TGUIKit views disable AppKit autoresizing by default.
        genericView.autoresizesSubviews = true
        hosting.autoresizingMask = [.width, .height]
        genericView.addSubview(hosting)
        self.host = hosting
        readyOnce()
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        host?.rootView = content()
    }
}

final class PGDetailController: PGHostedController {
    let destination: PGDestination
    private let generation: UUID
    private let service: PGService
    override var defaultBarTitle: String { service.signedIn ? destination.title : "Connect Pai" }
    override var defaultBarStatus: String? {
        if case .thread = destination { return nil }
        return destination.subtitle
    }
    init(_ context: AccountContext, service: PGService, destination: PGDestination) {
        self.generation = service.generation
        self.service = service
        self.destination = destination
        super.init(context)
    }
    override func content() -> AnyView {
        if !service.signedIn {
            return AnyView(PGDetailView(service: service, destination: .controls, palette: pgPalette()))
        }
        return AnyView(PGSessionDetail(service: service, generation: generation, destination: destination, palette: pgPalette()))
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        updateBackgroundColor(theme.controllerBackgroundMode)
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        (navigationController as? MajorNavigationController)?.closeSidebar()
    }
    override func didRemovedFromStack() {
        super.didRemovedFromStack()
        if service.selection == destination.id { service.selection = nil }
    }
}

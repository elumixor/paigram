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
        let letters = destination.title.split(separator: " ").prefix(2).map { String($0.prefix(1)).uppercased() }
        let seed = id.utf8.reduce(0) { ($0 + Int($1)) % 7 }
        let fallback = generateEmptyPhoto(size, type: .peer(colors: theme.colors.peerColors(seed), letter: letters, font: .avatar(18), cornerRadius: nil), bubble: false)
            |> map { ($0, false) }
        let portrait = Signal<(CGImage?, Bool), NoError> { subscriber in
            let task = Task { @MainActor in
                let image = await service.portrait(for: self.destination)
                if !Task.isCancelled, let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    let avatar = generateImage(size, contextGenerator: { size, ctx in
                        let rect = CGRect(origin: .zero, size: size)
                        ctx.clear(rect)
                        ctx.addEllipse(in: rect)
                        ctx.clip()
                        let side = min(cg.width, cg.height)
                        let crop = CGRect(x: (cg.width-side)/2, y: (cg.height-side)/2, width: side, height: side)
                        ctx.draw(cg.cropping(to: crop) ?? cg, in: rect)
                    })
                    subscriber.putNext((avatar, false))
                }
                subscriber.putCompletion()
            }
            return ActionDisposable { task.cancel() }
        }
        return fallback |> then(portrait)
    }
}

private func pgPalette() -> PGPalette {
    let c = theme.colors
    return PGPalette(background: Color(nsColor: c.background), text: Color(nsColor: c.text),
        secondary: Color(nsColor: c.grayText), line: Color(nsColor: c.border),
        input: Color(nsColor: c.grayBackground), accent: Color(nsColor: c.accent),
        selected: Color(nsColor: c.accentSelect), selectedText: Color(nsColor: c.underSelectedColor),
        incoming: Color(nsColor: c.bubbleBackground_incoming),
        outgoing: Color(nsColor: c.bubbleBackground_outgoing.first ?? c.accent),
        inText: Color(nsColor: c.textBubble_incoming), outText: Color(nsColor: c.textBubble_outgoing),
        inLink: Color(nsColor: c.linkBubble_incoming), outLink: Color(nsColor: c.linkBubble_outgoing), dark: c.isDark)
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

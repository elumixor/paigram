import AppKit
import SwiftSignalKit
import SwiftUI
import TGUIKit

func pgTabImage(_ color: NSColor) -> CGImage {
    let title = NSAttributedString(string: "Pai", attributes: [
        .font: NSFont.systemFont(ofSize: 19, weight: .semibold), .foregroundColor: color
    ])
    return generateImage(NSMakeSize(34, 26), contextGenerator: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        title.draw(at: NSPoint(x: (size.width - title.size().width) / 2, y: (size.height - title.size().height) / 2))
        NSGraphicsContext.restoreGraphicsState()
    })!
}

func pgWelcomeView(window: NSWindow, connect: @escaping () -> Void) -> NSView {
    let service = PGService(account: "standalone", window: window)
    let view = NSHostingView(rootView: PGWelcome(service: service, palette: pgPalette(), nativeTelegram: connect))
    view.sizingOptions = []
    return view
}

final class PGNavigation {
    let service: PGService
    private weak var main: MainViewController?
    private(set) var list: PGListController!

    init(_ main: MainViewController) {
        self.main = main
        service = PGService(account: String(main.context.peerId.toInt64()), window: main.context.window)
        list = PGListController(main.context, owner: self)
        service.onDisconnect = { [weak self] in self?.closeDetail() }
    }

    func closeDetail() {
        guard let main else { return }
        let root = main.context.bindings.rootNavigation()
        if root.controller is PGDetailController { root.close(animated: main.context.layout == .single) }
        service.selection = nil
    }

    func show(_ destination: PGDestination) {
        guard let main else { return }
        let root = main.context.bindings.rootNavigation()
        let previous = root.controller as? PGDetailController
        if previous?.destination.id == destination.id { return }
        let detail = PGDetailController(main.context, service: service, destination: destination)
        service.selection = destination.id
        root.push(detail, main.context.layout == .single || previous == nil)
        if let previous { root.removeImmediately(previous, depencyReady: detail) }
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

final class PGListController: PGHostedController {
    private weak var owner: PGNavigation?
    override var enableBack: Bool { false }

    init(_ context: AccountContext, owner: PGNavigation) {
        self.owner = owner
        super.init(context)
        bar = .init(height: 0)
    }
    override func content() -> AnyView {
        guard let owner else { return AnyView(EmptyView()) }
        return AnyView(PGHome(service: owner.service, palette: pgPalette()) { [weak owner] item in owner?.show(item) })
    }
}

private final class PGDetailController: PGHostedController {
    let destination: PGDestination
    private let generation: UUID
    private let service: PGService
    override var defaultBarTitle: String { destination.title }
    override var defaultBarStatus: String? { destination.subtitle }
    init(_ context: AccountContext, service: PGService, destination: PGDestination) {
        self.generation = service.generation
        self.service = service
        self.destination = destination
        super.init(context)
    }
    override func content() -> AnyView {
        AnyView(PGSessionDetail(service: service, generation: generation, destination: destination, palette: pgPalette()))
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        updateBackgroundColor(theme.controllerBackgroundMode)
    }
    override func didRemovedFromStack() {
        super.didRemovedFromStack()
        if service.selection == destination.id { service.selection = nil }
    }
}

import AppKit
import RLottie
import TelegramMedia
import TGUIKit

extension RLottieBridge: @retroactive R_LottieBridge {}

private final class PickerProbe: ViewController {
    var disappearances = 0
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        disappearances += 1
    }
}

private final class PanelNavigation: MajorNavigationController {
    let picker = PickerProbe(frame: .zero)
    override var sidebar: ViewController? { picker }
}

/// Exercise the production Telegram controls without loading accounts or opening a window.
@main
struct NativeCheck {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        makeRLottie = { RLottieBridge(json: $0, key: $1) }
        let args = Array(CommandLine.arguments.dropFirst())
        let spaces = PGSpace.folders
        let target = args.count > 1 ? spaces.first { $0.channel == args[1] } : .all
        guard let target else { throw PGFailure("Unknown source folder") }
        let width = args.count > 2 ? max(380, min(2000, Int(args[2]) ?? 980)) : 980
        let bounds = NSRect(x: 0, y: 0, width: width, height: 310)
        let window = AppWindow(contentRect: bounds,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.controlsHeight = PGTopBarLayout.height
        window.appearance = NSAppearance(named: .darkAqua)
        let tabs = TabBarController(frame: bounds)
        window.contentView = tabs.view
        window.layoutIfNeeded()
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let control = window.standardWindowButton(kind) else { throw PGFailure("Missing window control") }
            let frame = control.convert(control.bounds, to: tabs.view)
            guard abs(frame.midY - 17) < 1, frame.maxX <= Window.controlsInset else {
                throw PGFailure("Window button outside top bar: " + NSStringFromRect(frame))
            }
        }
        let chat = ViewController(frame: bounds)
        let navigation = PanelNavigation(ViewController.self, chat, window)
        navigation.loadViewIfNeeded(bounds)
        let split = navigation.genericView
        func verify(_ width: CGFloat, docked: Bool) {
            navigation.frame = NSRect(x: 0, y: 0, width: width, height: 310)
            split.layout()
            precondition(split.state == (docked ? .dual : .single))
            precondition((navigation.picker.view.superview != nil) == docked)
            precondition(chat.frame.width == width - (docked ? 350 : 0))
            if docked {
                precondition(navigation.picker.view.frame.maxX == width && navigation.picker.view.frame.width == 350)
            }
        }
        navigation.setSidebarEnabled(true)
        verify(980, docked: true)
        verify(729, docked: false)
        verify(730, docked: true)
        navigation.closeSidebar()
        verify(980, docked: false)
        precondition(navigation.picker.disappearances == 2)
        tabs.hideTabView(true)
        let symbols = ["person.crop.circle.fill", "phone.fill", "bubble.left.and.bubble.right.fill", "gearshape"]
        for symbol in symbols {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!
            let icon = image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
            tabs.add(tab: TabItem(image: icon, selectedImage: icon, controller: ViewController(frame: bounds)))
        }
        for i in [1, 0, 3, 2] {
            tabs.select(index: i)
            tabs.view.layoutSubtreeIfNeeded()
            precondition(tabs.current === tabs.tab(at: i).controller)
            precondition(tabs.current?.view.frame == bounds)
        }
        let content = tabs.current!.view
        content.wantsLayer = true
        let bg = NSColor(red: 0.095, green: 0.14, blue: 0.19, alpha: 1)
        content.layer?.backgroundColor = bg.cgColor
        let layout = PGTopBarLayout(width: CGFloat(width), controlsInset: Window.controlsInset, callsVisible: true)
        for size in [380, 650, 980, 1450] {
            for inset in [CGFloat.zero, Window.controlsInset] {
                for visible in [true, false] {
                    let bar = PGTopBarLayout(width: CGFloat(size), controlsInset: inset, callsVisible: visible)
                    precondition(bar.profile.minX > inset && bar.contacts.minX >= bar.profile.maxX)
                    precondition(bar.folders.height == 34 && bar.profile.midY == 17 && bar.contacts.midY == 17 && bar.calls.midY == 17)
                    precondition(bar.calls.minX >= bar.contacts.maxX && bar.search.minX >= bar.calls.maxX && bar.search.midY == 17 && bar.folders.minX > bar.search.maxX)
                    precondition(bar.folders.width > 140 && bar.folders.maxX == CGFloat(size))
                }
            }
        }
        for (frame, symbol, index) in [(layout.profile, "person.crop.circle.fill", 3),
                                       (layout.contacts, "person.crop.circle.fill", 0), (layout.calls, "phone.fill", 1),
                                       (layout.search, "magnifyingglass", 2)] {
            let item = ImageButton(frame: frame)
            let image = PGTopBarLayout.symbol(symbol, color: .lightGray)
            precondition(image.size == NSSize(width: 14, height: 14))
            item.set(image: image.precomposed(), for: .Normal)
            item.set(handler: { _ in tabs.select(index: index) }, for: .Click)
            content.addSubview(item)
            item.send(event: .Click)
            precondition(tabs.current === tabs.tab(at: index).controller)
            tabs.select(index: 2)
        }
        for space in PGSpace.sources {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 40, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = space.avatarBadge.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            space.avatarBadge.draw(in: CGRect(origin: .zero, size: rep.size))
            NSGraphicsContext.restoreGraphicsState()
            var white = 0, dark = 0
            for y in 0..<rep.pixelsHigh {
                for x in 0..<rep.pixelsWide {
                    let color = rep.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                    if x == 0 && y == 0 { precondition(color.alphaComponent < 0.01) }
                    if color.alphaComponent < 0.99 { continue }
                    if color.redComponent > 0.98 { white += 1 }
                    if color.redComponent < 0.6 { dark += 1 }
                }
            }
            let area = rep.pixelsWide * rep.pixelsHigh
            precondition(white > area / 3 && dark > area / 80, "Bad foreground or backing for " + space.title)
        }
        let folders = ScrollableSegmentView(frame: layout.folders)
        content.addSubview(folders)
        let theme = ScrollableSegmentTheme(background: bg, border: .darkGray, selector: .systemBlue,
            inactiveText: .lightGray, activeText: .systemBlue, textFont: .systemFont(ofSize: 14))
        folders.theme = theme
        var selection = PGSpace.all
        folders.didChangeSelectedItem = { item in selection = spaces[item.index] }
        func display(_ selected: PGSpace) {
            folders.updateItems(spaces.enumerated().map { index, space in
                ScrollableSegmentItem(title: space.title, index: index, uniqueId: -100 - Int64(space.rawValue), selected: space == selected,
                    insets: NSEdgeInsets(top: 0, left: 10, bottom: 1, right: 10), leadingIcon: space.folderIcon(space == selected ? theme.activeText : theme.inactiveText),
                    icon: nil, theme: theme, equatable: UIEquatable(0))
            }, animated: false)
            folders.layoutSubtreeIfNeeded()
        }
        display(.all)
        for folder in PGSpace.tabs + [.all, target] {
            let controls = folders.scrollView.documentView!.subviews.compactMap { $0 as? Control }
                .sorted { $0.frame.minX < $1.frame.minX }
            guard controls.count == spaces.count else { throw PGFailure("Missing folder controls") }
            let tab = controls[spaces.firstIndex(of: folder)!]
            if spaces.contains(folder) {
                guard let icon = tab.subviews.compactMap({ $0 as? ImageView }).first(where: { $0.nsImage != nil }),
                      icon.frame.size == PGTopBarLayout.iconSize, icon.isEventLess, tab.bounds.contains(icon.frame),
                      let title = tab.subviews.first(where: { $0 is TextView }),
                      title.frame.minX >= icon.frame.maxX + 5 else {
                    throw PGFailure("Missing or overlapping source icon for " + folder.title)
                }
            }
            tab.send(event: .Click)
            guard selection == folder else { throw PGFailure("Wrong selected folder") }
            display(selection)
        }
        for (index, label) in ["Design review", "Travel plans", "Budget meeting", "Follow up"].enumerated() {
            let text = NSTextField(labelWithString: label)
            text.font = .systemFont(ofSize: 14)
            text.textColor = .white
            text.frame = NSRect(x: 20, y: 54 + 70 * index, width: 240, height: 22)
            content.addSubview(text)
        }
        for (i, label) in ["Unpin", "Delete", "Archive"].enumerated() {
            let action = LAnimationButton(animation: ["anim_unpin", "anim_delete", "anim_archive"][i], size: NSSize(width: 40, height: 40))
            let title = TextViewLabel()
            title.attributedString = .initialize(string: label, color: .white, font: NSFont.medium(11))
            title.sizeToFit()
            action.addSubview(title)
            action.styleReveal(color: [NSColor.systemGreen, .systemRed, .darkGray][i], title: title)
            action.frame = NSRect(x: CGFloat(180 + i * 50), y: 80, width: PGRevealMetrics.cell, height: 70)
            content.addSubview(action)
            action.playRevealIfNeeded()
        }
        let header = PGChatSurfaces(frame: .zero)
        let composer = PGChatSurfaces(frame: .zero)
        for w in [380, 629, 630, 900, 1200, max(380, width - 350)] {
            let wide = CGFloat(w) >= PGChatSurfaces.inlinePinWidth
            header.frame = NSRect(x: 350, y: 34, width: w, height: 50)
            header.header(actionsStart: CGFloat(w - 148), pinned: wide, tint: .darkGray)
            for h in [50, 106, 50] {
                composer.frame = NSRect(x: 350, y: 260, width: w, height: h)
                composer.composer(attachment: 30, action: CGFloat(w - 32), tint: .darkGray)
                for view in [header, composer] {
                    let frames = view.subviews.filter { !$0.isHidden }.map(\.frame)
                    precondition(frames.count == ((view === header && !wide) ? 2 : 3))
                    precondition(frames.allSatisfy { view.bounds.contains($0) })
                    precondition(zip(frames, frames.dropFirst()).allSatisfy { $0.maxX + 8 <= $1.minX })
                    precondition(view.hitTest(.zero) == nil)
                }
            }
        }
        for w in [300, 385, 853] {
            for attachment in [true, false] {
                composer.frame = NSRect(x: 350, y: 260, width: w, height: 106)
                composer.linkedComposer = (attachment, .darkGray)
                composer.layoutSubtreeIfNeeded()
                let frames = composer.subviews.filter { !$0.isHidden }.map(\.frame)
                precondition(frames.count == (attachment ? 3 : 2))
                precondition(frames.first?.minX == 10 && frames.last?.maxX == CGFloat(w - 10))
                precondition(frames[frames.count - 2].height == 96 && frames.last?.height == 40)
                precondition(zip(frames, frames.dropFirst()).allSatisfy { $0.maxX + PGChatSurfaces.spacing == $1.minX })
            }
        }
        composer.linkedComposer = nil
        composer.frame = NSRect(x: 350, y: 260, width: max(380, width - 350), height: 50)
        composer.composer(attachment: 30, action: composer.bounds.width - 32, tint: .darkGray)
        if width >= 730 {
            content.addSubview(header)
            content.addSubview(composer)
            for (index, space) in PGSpace.sources.enumerated() {
                let badge = NSImageView(frame: NSRect(x: 374 + 34 * index, y: 130, width: 20, height: 20))
                badge.image = space.avatarBadge
                content.addSubview(badge)
            }
        }
        tabs.view.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 800_000_000)
        precondition(!window.isVisible && !window.isKeyWindow)
        let actions = content.subviews.compactMap { $0 as? LAnimationButton }
        precondition(actions.count == 3)
        for action in actions {
            let title = action.subviews.first { $0 is TextViewLabel }!
            let animation = action.subviews.first { $0 is LottiePlayerView }!
            let circle = action.subviews.first { $0.layer?.cornerRadius == PGRevealMetrics.disc / 2 }!
            precondition(action.bounds.contains(title.frame) && title.frame.minY > circle.frame.maxY)
            // Telegram's Lottie canvases include transparent padding. Check the visible glyph.
            let contents = animation.layer!.sublayers!.last!.contents!
            let image = NSBitmapImageRep(cgImage: contents as! CGImage)
            var painted = 0
            for y in 0..<image.pixelsHigh {
                for x in 0..<image.pixelsWide where (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
                    let bottom = animation.frame.minY + CGFloat(y + 1) * animation.frame.height / CGFloat(image.pixelsHigh)
                    precondition(bottom < title.frame.minY)
                    painted += 1
                }
            }
            precondition(painted > 0)
        }
        if let file = CommandLine.arguments.dropFirst().first, let rep = tabs.view.bitmapImageRepForCachingDisplay(in: bounds) {
            let bitmap = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
            bitmap.translateBy(x: 0, y: bounds.height)
            bitmap.scaleBy(x: 1, y: -1)
            tabs.view.layer!.render(in: bitmap)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
        }
        print("Top bar, picker split transitions, chat surfaces, source badges, folder switching and swipe layout passed")
    }
}

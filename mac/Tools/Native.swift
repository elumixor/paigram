import AppKit
import RLottie
import TelegramMedia
import TGUIKit

extension RLottieBridge: @retroactive R_LottieBridge {}

/// Exercise the production Telegram controls without loading accounts or opening a window.
@main
struct NativeCheck {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        makeRLottie = { RLottieBridge(json: $0, key: $1) }
        let bounds = NSRect(x: 0, y: 0, width: 330, height: 310)
        let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        let tabs = TabBarController(frame: bounds)
        window.contentView = tabs.view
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
        let folders = ScrollableSegmentView(frame: NSRect(x: 0, y: 0, width: 330, height: 40))
        content.addSubview(folders)
        let theme = ScrollableSegmentTheme(background: bg, border: .darkGray, selector: .systemBlue,
            inactiveText: .lightGray, activeText: .systemBlue, textFont: .systemFont(ofSize: 14))
        folders.theme = theme
        let titles = ([PGSpace.all] + PGSpace.tabs).map(\.title)
        for selected in [PGSpace.all, .muted, .email, .all].map(\.rawValue) {
            folders.updateItems(titles.enumerated().map { index, title in
                ScrollableSegmentItem(title: title, index: index, uniqueId: -100 - Int64(index), selected: index == selected,
                    insets: NSEdgeInsets(top: 0, left: 10, bottom: 6, right: 10), icon: nil, theme: theme, equatable: UIEquatable(0))
            }, animated: false)
            folders.layoutSubtreeIfNeeded()
            precondition(folders.contains(Int32(-100 - selected)))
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
        print("Native tab selection, full-height content, folder switching and swipe layout passed")
    }
}

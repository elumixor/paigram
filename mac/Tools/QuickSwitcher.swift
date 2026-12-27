import ColorPalette
import ThemeSettings
private final class FixtureSelection: TableViewDelegate {
    func selectionDidChange(row: Int, item: TableRowItem, byClick: Bool, isNew: Bool) {}
    func selectionWillChange(row: Int, item: TableRowItem, byClick: Bool) -> Bool { item is GeneralInteractedRowItem }
    func isSelectable(row: Int, item: TableRowItem) -> Bool { true }
}

@_cdecl("pg_check")
public func pg_check() {
    NSApplication.shared.setActivationPolicy(.prohibited)
    telegramUpdateTheme(generateTheme(palette: nightAccentPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper()), animated: false)
    let size = QuickSwitcherLayout.size
    let bounds = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
    let menu = QuickSwitcherView(frame: bounds)
    window.contentView = menu
    menu.searchView.change(state: .Focus, false)
    menu.searchView.setString("t")
    let table = menu.tableView
    let selection = FixtureSelection()
    table.delegate = selection
    defer { withExtendedLifetime(selection) {} }
    var choices = PGSpace.tabs.map { PGFolderChoice(id: .source($0), title: $0.title) }
    choices.insert(PGFolderChoice(id: .personal(42), title: "Travel plans, itinerary and hotel reservations for September"), at: 1)
    var opened: PGFolderChoice.ID?
    for choice in choices {
        let row = QuickSwitcherLayout.folderRow(choice, size: size, stableId: choice.id, action: { opened = choice.id })
        _ = row.makeSize(size.width, oldWidth: 0)
        precondition(row.height == QuickSwitcherLayout.rowHeight)
        _ = table.addItem(item: row)
    }
    func render(_ name: String) {
        menu.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        precondition(!window.isVisible && !window.isKeyWindow)
        precondition(table.frame.height == 7 * QuickSwitcherLayout.rowHeight)
        precondition(menu.textView.frame.minY >= table.frame.maxY && menu.textView.frame.maxY <= bounds.height)
        let rep = menu.bitmapImageRepForCachingDisplay(in: bounds)!
        let bitmap = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
        bitmap.translateBy(x: 0, y: bounds.height)
        bitmap.scaleBy(x: 1, y: -1)
        menu.layer!.render(in: bitmap)
        // AppKit skips the layer delegate pass for ordered-out windows.
        // Run the same draw callbacks in the flipped coordinate space of each row.
        var visible = 0
        for n in choices.indices {
            guard let row = table.item(at: n).view as? GeneralInteractedRowView else { continue }
            let surface = row.containerView
            let rect = surface.convert(surface.bounds, to: menu)
            guard rect.intersects(table.frame) else { continue }
            precondition(table.frame.contains(rect) && rect.width == bounds.width)
            visible += 1
            bitmap.saveGState()
            bitmap.clip(to: rect)
            bitmap.translateBy(x: rect.minX, y: rect.minY)
            surface.layer!.draw(in: bitmap)
            bitmap.restoreGState()
        }
        precondition(visible == 7)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name + ".png"))
    }
    table.selectNext(false)
    render("menu")
    precondition(table.selectedItem()?.stableId == AnyHashable(choices[0].id))
    for (n, choice) in choices.enumerated() {
        if n > 0 { table.selectNext() }
        guard let row = table.selectedItem() as? GeneralInteractedRowItem else { fatalError("Missing selected row") }
        precondition(row.stableId == AnyHashable(choice.id))
        row.action()
        precondition(opened == choice.id)
    }
    render("scrolled")
    table.selectPrev()
    precondition(table.selectedItem()?.stableId == AnyHashable(choices[choices.count - 2].id))
    print("Offscreen Quick Switcher passed for", choices.count, "rows")
}

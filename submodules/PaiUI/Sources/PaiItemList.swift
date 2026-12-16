import Display
import Foundation
import ItemListUI
import TelegramPresentationData
import UIKit

/// The rows of pai's screens built on Telegram's own item list (Settings › pai, Approvals, a card's screen), so they
/// read as Telegram's settings do: section headers and footers, rows with a value on the right or under the title,
/// action rows and switches, all in the glass style. A row with a `key` reports its tap or switch to the screen
/// (`PaiListArguments`); its id is its place and its item's kind, so a row that changes kind is a new row.
struct PaiListRow: ItemListNodeEntry {
    enum Style: Equatable {
        case regular
        case bold
        case mono
    }

    enum Kind: Equatable {
        case header(String)
        case footer(String)
        /// A title and its value: on the right, or under the title when `below` (both wrap, never cut).
        case row(icon: PaiListIcon?, title: String, value: String, style: Style, below: Bool)
        case button(String, ItemListActionKind)
        case toggle(icon: PaiListIcon?, title: String, on: Bool, enabled: Bool)

        fileprivate var itemClass: Int {
            switch self {
            case .header: return 0
            case .footer: return 1
            case .row: return 2
            case .button: return 3
            case .toggle: return 4
            }
        }
    }

    struct Id: Hashable, Comparable {
        let order: Int
        let itemClass: Int

        static func <(lhs: Id, rhs: Id) -> Bool { (lhs.order, lhs.itemClass) < (rhs.order, rhs.itemClass) }
    }

    let section: ItemListSectionId
    let stableId: Id
    let kind: Kind
    let key: String?

    var tag: ItemListItemTag? { key.map(PaiListTag.init) }

    static func <(lhs: PaiListRow, rhs: PaiListRow) -> Bool { lhs.stableId < rhs.stableId }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PaiListArguments
        let tap: (() -> Void)? = key.map { key in { arguments.tap(key) } }
        switch kind {
        case let .header(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text.uppercased(), sectionId: section)
        case let .footer(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: section)
        case let .row(icon, title, value, style, below):
            let theme = presentationData.theme.list
            let size = presentationData.fontSize.itemListBaseFontSize
            let titleFont: UIFont
            switch style {
            case .regular: titleFont = Font.regular(size)
            case .bold: titleFont = Font.semibold(size)
            case .mono: titleFont = Font.monospace(floor(size * 13.0 / 17.0))
            }
            return ItemListDisclosureItem(
                presentationData: presentationData,
                systemStyle: .glass,
                icon: icon?.image,
                title: title,
                attributedTitle: NSAttributedString(string: title, font: titleFont, textColor: theme.itemPrimaryTextColor),
                label: value,
                labelStyle: below ? .multilineDetailText : .text,
                sectionId: section,
                style: .blocks,
                disclosureStyle: tap == nil ? .none : .arrow,
                action: tap,
                tag: tag
            )
        case let .button(title, kind):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: kind, alignment: .natural, sectionId: section, style: .blocks, action: tap ?? {})
        case let .toggle(icon, title, on, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: icon?.image, title: title, value: on, enabled: enabled, sectionId: section, style: .blocks, updated: { value in
                if let key { arguments.toggle(key, value) }
            })
        }
    }
}

/// What a pai screen does on a row's tap or switch, by the row's key.
final class PaiListArguments {
    let tap: (String) -> Void
    let toggle: (String, Bool) -> Void

    init(tap: @escaping (String) -> Void, toggle: @escaping (String, Bool) -> Void = { _, _ in }) {
        self.tap = tap
        self.toggle = toggle
    }
}

/// A row by its key, for the list to scroll to (`ensureVisibleItemTag`).
struct PaiListTag: ItemListItemTag {
    let key: String

    func isEqual(to other: ItemListItemTag) -> Bool { (other as? PaiListTag)?.key == key }
}

/// Builds a screen's rows in order, section by section.
struct PaiListRows {
    private(set) var rows: [PaiListRow] = []
    private var section: Int32 = -1
    private var index = 0

    /// Starts the next section, with its header when given.
    mutating func section(_ header: String? = nil) {
        section += 1
        index = 0
        if let header { add(.header(header)) }
    }

    mutating func add(_ kind: PaiListRow.Kind, key: String? = nil) {
        rows.append(PaiListRow(section: ItemListSectionId(section), stableId: PaiListRow.Id(order: Int(section) * 1000 + index, itemClass: kind.itemClass), kind: kind, key: key))
        index += 1
    }

    mutating func footer(_ text: String?) {
        if let text, !text.isEmpty { add(.footer(text)) }
    }

    mutating func row(_ title: String, _ value: String = "", icon: PaiListIcon? = nil, style: PaiListRow.Style = .regular, below: Bool = false, key: String? = nil) {
        add(.row(icon: icon, title: title, value: value, style: style, below: below), key: key)
    }

    mutating func button(_ title: String, _ kind: ItemListActionKind = .generic, key: String) {
        add(.button(title, kind), key: key)
    }

    mutating func toggle(_ title: String, on: Bool, enabled: Bool = true, icon: PaiListIcon? = nil, key: String) {
        add(.toggle(icon: icon, title: title, on: on, enabled: enabled), key: key)
    }
}

/// A settings icon in Telegram's style: an SF Symbol in white on a rounded square of one colour.
struct PaiListIcon: Equatable {
    let symbol: String
    let color: UInt32

    static let iphone = PaiListIcon(symbol: "iphone", color: 0x0079FF)
    static let watch = PaiListIcon(symbol: "applewatch", color: 0x34C759)
    static let mac = PaiListIcon(symbol: "laptopcomputer", color: 0x8E8E93)
    static let unlock = PaiListIcon(symbol: "lock.open.fill", color: 0xFF9F0A)
    static let lock = PaiListIcon(symbol: "lock.fill", color: 0xFF9F0A)
    static let frozen = PaiListIcon(symbol: "snowflake", color: 0xFF453A)

    private static var cache: [String: UIImage] = [:]

    var image: UIImage? {
        let key = "\(symbol)/\(color)"
        if let image = Self.cache[key] { return image }
        let glyph = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))?.withTintColor(.white, renderingMode: .alwaysOriginal)
        let image = generateImage(CGSize(width: 30, height: 30), rotatedContext: { size, context in
            context.clear(CGRect(origin: .zero, size: size))
            context.addPath(UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 8).cgPath)
            context.setFillColor(UIColor(rgb: color).cgColor)
            context.fillPath()
            guard let glyph else { return }
            UIGraphicsPushContext(context)
            glyph.draw(in: CGRect(x: (size.width - glyph.size.width) / 2, y: (size.height - glyph.size.height) / 2, width: glyph.size.width, height: glyph.size.height))
            UIGraphicsPopContext()
        })
        Self.cache[key] = image
        return image
    }
}

/// The state and controller of an item list screen: its title, its rows and what its rows do.
func paiListState(_ presentationData: PresentationData, title: ItemListControllerTitle, rows: PaiListRows, arguments: PaiListArguments, left: ItemListNavigationButton? = nil, emptyState: ItemListControllerEmptyStateItem? = nil, visible: String? = nil) -> (ItemListControllerState, (ItemListNodeState, PaiListArguments)) {
    let data = ItemListPresentationData(presentationData)
    let controller = ItemListControllerState(presentationData: data, title: title, leftNavigationButton: left, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
    let list = ItemListNodeState(presentationData: data, entries: rows.rows, style: .blocks, ensureVisibleItemTag: visible.map(PaiListTag.init), emptyStateItem: emptyState, animateChanges: true)
    return (controller, (list, arguments))
}

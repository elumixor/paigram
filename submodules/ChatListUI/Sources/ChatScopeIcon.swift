import UIKit
import ComponentFlow
import TelegramPresentationData

/// Only the glyph is custom. Telegram supplies the tab, selection lens, badge and gestures.
final class ChatScopeIcon: Component {
    let id: String
    let title: String
    let selected: Bool
    let theme: PresentationTheme

    init(id: String, title: String, selected: Bool, theme: PresentationTheme) {
        self.id = id
        self.title = title
        self.selected = selected
        self.theme = theme
    }

    static func ==(lhs: ChatScopeIcon, rhs: ChatScopeIcon) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title && lhs.selected == rhs.selected && lhs.theme === rhs.theme
    }

    func makeView() -> UIImageView {
        let view = UIImageView()
        view.contentMode = .center
        view.isAccessibilityElement = true
        return view
    }

    func update(view: UIImageView, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        let symbol: String
        switch id {
        case "": symbol = "square.grid.2x2.fill"
        case "telegram": symbol = "paperplane.fill"
        case "agents": symbol = "person.2.fill"
        case "requests": symbol = "checklist"
        case "email": symbol = "envelope.fill"
        case "whatsapp": symbol = "phone.fill"
        case "viber": symbol = "phone.bubble.fill"
        case "datovka": symbol = "building.columns.fill"
        default: symbol = "bubble.left.fill"
        }
        let color = selected ? theme.list.itemAccentColor : theme.list.itemPrimaryTextColor
        if id == "linkedin" {
            view.image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 22)).image { _ in
                ("in" as NSString).draw(at: .zero, withAttributes: [.font: UIFont.systemFont(ofSize: 18, weight: .heavy), .foregroundColor: color])
            }
        } else {
            view.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
            view.tintColor = color
        }
        view.accessibilityLabel = title
        view.accessibilityTraits = selected ? [.button, .selected] : .button
        return CGSize(width: 18, height: 24)
    }
}

import Display
import SwiftUI
import TelegramCore
import TelegramPresentationData
import UIKit

/// Telegram's chat design as the group chat's SwiftUI parts read it, taken from the user's current presentation data
/// (theme, wallpaper, bubble corners, font size): the bubbles' fills, strokes and text colours, the service pills, the
/// input panel, and the bubble pictures themselves, drawn by Telegram's own `messageBubbleImage`, so the group chat
/// follows whatever theme and wallpaper he picked. Handed down as `\.paiLook`; a screen without one reads the day
/// theme.
@available(iOS 16.0, *)
struct PaiChatLook {
    /// One side's bubbles.
    struct Side {
        let fill: [UIColor]
        let stroke: UIColor
        let text: Color
        let secondary: Color
        let link: Color
        let accent: Color
    }

    let incoming: Side
    let outgoing: Side
    /// The date and event pills, drawn over the wallpaper.
    let serviceFill: Color
    let serviceText: Color
    let panelControl: Color
    let fieldText: Color
    let placeholder: Color
    let sendFill: Color
    let sendForeground: Color
    let accent: Color
    let mainRadius: CGFloat
    let dark: Bool
    private let chat: PresentationThemeChat
    private let wallpaper: TelegramWallpaper
    private let images: PaiBubbleImages

    init(presentationData: PresentationData) {
        self.init(theme: presentationData.theme, wallpaper: presentationData.chatWallpaper, corners: presentationData.chatBubbleCorners)
    }

    init(theme: PresentationTheme, wallpaper: TelegramWallpaper, corners: PresentationChatBubbleCorners) {
        let hasWallpaper = wallpaper.hasWallpaper
        func side(_ incoming: Bool) -> Side {
            let colors = incoming ? theme.chat.message.incoming : theme.chat.message.outgoing
            let bubble = bubbleColorComponents(theme: theme, incoming: incoming, wallpaper: hasWallpaper)
            return Side(fill: bubble.fill, stroke: bubble.stroke, text: Color(colors.primaryTextColor), secondary: Color(colors.secondaryTextColor), link: Color(colors.linkTextColor), accent: Color(colors.accentTextColor))
        }
        let service = serviceMessageColorComponents(theme: theme, wallpaper: wallpaper)
        let input = theme.chat.inputPanel
        incoming = side(true)
        outgoing = side(false)
        serviceFill = Color(service.fill)
        serviceText = Color(service.primaryText)
        panelControl = Color(input.panelControlColor)
        fieldText = Color(input.inputTextColor)
        placeholder = Color(input.inputPlaceholderColor)
        sendFill = Color(input.actionControlFillColor)
        sendForeground = Color(input.actionControlForegroundColor)
        accent = Color(theme.list.itemAccentColor)
        mainRadius = CGFloat(corners.mainRadius)
        dark = theme.overallDarkAppearance
        chat = theme.chat
        self.wallpaper = wallpaper
        images = PaiBubbleImages(mainRadius: CGFloat(corners.mainRadius), auxiliaryRadius: CGFloat(corners.auxiliaryRadius))
    }

    func side(incoming: Bool) -> Side { incoming ? self.incoming : outgoing }

    /// A bubble picture as Telegram draws it, stretchable: filled with the side's colour (white when the fill is a
    /// gradient, to mask it), its tail on the last of a run.
    func bubble(incoming: Bool, place: PaiGroupItems.Place, mask: Bool) -> UIImage {
        let side = side(incoming: incoming)
        return images.image(incoming: incoming, neighbors: place.neighbors, mask: mask) { neighbors, radii in
            messageBubbleImage(maxCornerRadius: radii.main, minCornerRadius: radii.auxiliary, incoming: incoming, fillColor: mask ? .white : side.fill.first ?? .white, strokeColor: mask ? .clear : side.stroke, neighbors: neighbors, theme: chat, wallpaper: wallpaper, knockout: false, alwaysFillColor: mask)
        }
    }

    /// The day theme on Telegram's default wallpaper, for a screen with no presentation data handed down.
    static let fallback = PaiChatLook(theme: defaultPresentationTheme, wallpaper: .builtin(WallpaperSettings()), corners: PresentationChatBubbleCorners(mainRadius: 16, auxiliaryRadius: 8, mergeBubbleCorners: true))
}

/// The bubble pictures of one theme, made once each.
private final class PaiBubbleImages {
    struct Radii {
        let main: CGFloat
        let auxiliary: CGFloat
    }

    private let radii: Radii
    private var cache: [String: UIImage] = [:]

    init(mainRadius: CGFloat, auxiliaryRadius: CGFloat) {
        radii = Radii(main: mainRadius, auxiliary: auxiliaryRadius)
    }

    func image(incoming: Bool, neighbors: MessageBubbleImageNeighbors, mask: Bool, draw: (MessageBubbleImageNeighbors, Radii) -> UIImage) -> UIImage {
        let key = "\(incoming)|\(neighbors)|\(mask)"
        if let cached = cache[key] { return cached }
        let image = draw(neighbors, radii)
        cache[key] = image
        return image
    }
}

@available(iOS 16.0, *)
extension PaiGroupItems.Place {
    /// Telegram's name for where a bubble sits in its run: the first has one below, the last one above (and the tail).
    var neighbors: MessageBubbleImageNeighbors {
        switch (first, last) {
        case (true, true): return .none
        case (true, false): return .top(side: false)
        case (false, true): return .bottom
        case (false, false): return .both
        }
    }
}

@available(iOS 16.0, *)
private struct PaiChatLookKey: EnvironmentKey {
    static let defaultValue = PaiChatLook.fallback
}

@available(iOS 16.0, *)
extension EnvironmentValues {
    var paiLook: PaiChatLook {
        get { self[PaiChatLookKey.self] }
        set { self[PaiChatLookKey.self] = newValue }
    }
}

/// The look of the screen now, swapped whenever his theme or wallpaper changes.
@available(iOS 16.0, *)
final class PaiChatLookHolder: ObservableObject {
    weak var controller: PaiConversationController?
    @Published var look: PaiChatLook

    init(_ look: PaiChatLook) {
        self.look = look
    }
}

@available(iOS 16.0, *)
extension View {
    /// Telegram's floating glass on iOS 26, its thick material before.
    @ViewBuilder func paiGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    /// A card's surface in the chat: the incoming bubble's colour, Telegram's corner.
    func paiCardSurface(_ look: PaiChatLook) -> some View {
        background(Color(look.incoming.fill.first ?? .secondarySystemBackground), in: RoundedRectangle(cornerRadius: look.mainRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: look.mainRadius, style: .continuous).stroke(Color(look.incoming.stroke), lineWidth: 0.5))
    }
}

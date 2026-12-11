import UIKit

/// Presents a UIKit controller as a modal on the topmost controller of the key window. SwiftUI's own presentations
/// (`.sheet`, `.photosPicker`, `.fileImporter`) from inside Telegram's controller tree go through Telegram's
/// `ViewController.present`/`dismiss` overrides, where a dismiss pops the screen instead; this skips them.
enum PaiModal {
    @MainActor static func present(_ controller: UIViewController) {
        topController()?.present(controller, animated: true)
    }

    @MainActor private static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}

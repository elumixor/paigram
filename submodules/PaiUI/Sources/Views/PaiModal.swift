import UIKit

/// Presents a UIKit controller as a modal on the topmost controller of the key window. SwiftUI's own presentations
/// (`.sheet`, `.photosPicker`, `.fileImporter`) from inside Telegram's controller tree go through Telegram's
/// `ViewController.present`/`dismiss` overrides, where a dismiss pops the screen instead; this skips them.
enum PaiModal {
    /// False when it is not shown: no window to present on yet (a cold launch from a link), or UIKit refused it (the
    /// top controller still presenting or dismissing), which leaves the controller without its presenter.
    @discardableResult
    @MainActor static func present(_ controller: UIViewController) -> Bool {
        guard let top = topController() else { return false }
        top.present(controller, animated: true)
        return controller.presentingViewController != nil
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

import SwiftUI
import UIKit

/// An agent's colours from its hue, as the web's group chat draws them (pai.css): `oklch(0.6 0.16 hue)` mixed in OKLCH,
/// whose lightness is perceptual, so every hue reads alike. Its name is that colour mixed 74% with the ink (dark in
/// light mode, light in dark mode); its bubble the same colour mixed into the bubble's base, 7% in light mode and 13%
/// in dark.
@available(iOS 16.0, *)
enum PaiAgentColor {
    private struct OKLCH {
        let lightness: Double
        let chroma: Double
        let hue: Double

        /// This colour mixed with an achromatic one of `lightness` (its hue is powerless, so this one's stays).
        func mixed(_ share: Double, withGrey lightness: Double) -> OKLCH {
            OKLCH(lightness: share * self.lightness + (1 - share) * lightness, chroma: share * chroma, hue: hue)
        }

        var uiColor: UIColor {
            let a = chroma * cos(hue * .pi / 180), b = chroma * sin(hue * .pi / 180)
            let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
            let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
            let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
            let encode = { (linear: Double) -> CGFloat in
                let clamped = min(max(linear, 0), 1)
                return CGFloat(clamped <= 0.0031308 ? 12.92 * clamped : 1.055 * pow(clamped, 1 / 2.4) - 0.055)
            }
            return UIColor(
                red: encode(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                green: encode(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                blue: encode(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
                alpha: 1
            )
        }
    }

    private static func tone(_ slug: String) -> OKLCH {
        OKLCH(lightness: 0.6, chroma: 0.16, hue: Double(PaiAvatars.hue(slug)) * 360)
    }

    private static func dynamic(light: OKLCH, dark: OKLCH) -> Color {
        let light = light.uiColor, dark = dark.uiColor
        return Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// Its name over its bubbles: readable on either backdrop whatever the hue.
    static func name(_ slug: String) -> Color {
        let tone = tone(slug)
        return dynamic(light: tone.mixed(0.74, withGrey: 0), dark: tone.mixed(0.74, withGrey: 1))
    }

    /// Its bubbles: the base bubble grey (`secondarySystemBackground`, OKLCH lightness 0.966 and 0.235) tinted by its hue.
    static func bubble(_ slug: String) -> Color {
        let tone = tone(slug)
        return dynamic(light: tone.mixed(0.07, withGrey: 0.966), dark: tone.mixed(0.13, withGrey: 0.235))
    }
}

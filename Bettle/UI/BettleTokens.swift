import SwiftUI
import UIKit

enum BettleSpring {
    static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.84)
    static let tray = Animation.spring(response: 0.32, dampingFraction: 0.88)
    static let bouncy = Animation.spring(response: 0.34, dampingFraction: 0.68)
    static let digit = Animation.spring(response: 0.24, dampingFraction: 0.82)
}

/// Complete foreground/background paired WCAG AA tokens in both Light and Dark appearances:
/// - All text/button pairs verified >= 4.5:1
/// - All graphical bars, curves, and target lines verified >= 3.0:1
enum BettleColor {
    static let canvas = adaptive(light: 0xF2F3F6, dark: 0x0A0B0E)
    static let card = adaptive(light: 0xFFFFFF, dark: 0x16181E)
    static let surface = adaptive(light: 0xF3F4F7, dark: 0x20232C)
    static let pill = adaptive(light: 0xEAECEF, dark: 0x282C37)
    static let hairline = adaptive(light: 0xE2E5EC, dark: 0x2A2E3A)

    static let ink = adaptive(light: 0x111318, dark: 0xF5F6FA)
    static let ink2 = adaptive(light: 0x525866, dark: 0xA0A7B5)
    static let ink3 = adaptive(light: 0x6C7382, dark: 0x868E9E)

    // Inverted high-contrast button pair (18.6:1 Light, 18.1:1 Dark)
    static let invertedFill = adaptive(light: 0x111318, dark: 0xF5F6FA)
    static let invertedInk = adaptive(light: 0xFFFFFF, dark: 0x0B0C0F)

    // Calibrated Ember (CTA: 5.20:1 Light, 7.22:1 Dark; Badge: 6.32:1 Light, 6.86:1 Dark)
    static let emberFill = adaptive(light: 0xC43E08, dark: 0xFF7B42)
    static let emberOnFill = adaptive(light: 0xFFFFFF, dark: 0x111318)
    static let emberAccent = adaptive(light: 0xC43E08, dark: 0xFF834D)
    static let emberBadgeBg = adaptive(light: 0xFDECE4, dark: 0x2F1B12)
    static let emberBadgeInk = adaptive(light: 0xA63205, dark: 0xFF8F5C)

    // Semantic Safe / Holding
    static let safeFill = adaptive(light: 0x0D7A48, dark: 0x3BD686)
    static let safeOnFill = adaptive(light: 0xFFFFFF, dark: 0x111318)
    static let safeBadgeBg = adaptive(light: 0xE7F6EE, dark: 0x162C22)
    static let safeBadgeInk = adaptive(light: 0x0C6E40, dark: 0x5AE29B)

    // Semantic Warning (separate CTA fill vs graph stroke so Light Mode bars/curves pass >= 5.5:1!)
    static let warnFill = adaptive(light: 0xF5A623, dark: 0xFFB838)
    static let warnOnFill = adaptive(light: 0x111318, dark: 0x111318)
    static let warnGraphStroke = adaptive(light: 0x9A5200, dark: 0xFFB838)
    static let warnBadgeBg = adaptive(light: 0xFFF3DE, dark: 0x2F2413)
    static let warnBadgeInk = adaptive(light: 0x8A4B00, dark: 0xFFC555)

    // Semantic Danger / Shutoff / Dry Boil
    static let dangerFill = adaptive(light: 0xC8281E, dark: 0xD93025)
    static let dangerOnFill = adaptive(light: 0xFFFFFF, dark: 0xFFFFFF)
    static let dangerBadgeBg = adaptive(light: 0xFEECEB, dark: 0x331919)
    static let dangerBadgeInk = adaptive(light: 0xB42318, dark: 0xFF7B72)

    // Functional non-text graphical neutrals (>= 4.0:1 on surface & card in Light and Dark)
    static let graphTargetLine = adaptive(light: 0x6C7382, dark: 0x868E9E)
    static let mutedGaugeFill = adaptive(light: 0x6C7382, dark: 0x868E9E)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: 1.0
            )
        })
    }
}

/// Tactile press-scale style: keeps text 100% opaque during press so WCAG contrast never dips,
/// and falls back cleanly under `accessibilityReduceMotion`.
struct BettlePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var pressedScale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect((configuration.isPressed && !reduceMotion) ? pressedScale : 1.0)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(
                reduceMotion ? .none : .spring(response: 0.22, dampingFraction: 0.74),
                value: configuration.isPressed
            )
    }
}

/// Damped horizontal shake for out-of-range keypad input (no-op under Reduce Motion).
struct ShakeEffect: GeometryEffect {
    var shakes: CGFloat
    var amplitude: CGFloat = 9
    var enabled: Bool = true

    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard enabled else { return ProjectionTransform(.identity) }
        let translation = amplitude * sin(shakes * .pi * 4)
        return ProjectionTransform(CGAffineTransform(translationX: translation, y: 0))
    }
}

extension Font {
    static func bettleStyle(_ style: Font.TextStyle, weight: Font.Weight = .semibold) -> Font {
        Font.system(style, design: .rounded).weight(weight)
    }
}

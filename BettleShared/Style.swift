import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Unified Bettle v2 Design Tokens — shared across Widgets, Live Activity, Dynamic Island,
/// Apple Watch, and Watch Complications so every surface speaks the exact same paired WCAG palette
/// and SF Pro Rounded tabular typography as the main iPhone instrument.
public enum Style {
    public static let s4: CGFloat = 4
    public static let s8: CGFloat = 8
    public static let s12: CGFloat = 12
    public static let s16: CGFloat = 16
    public static let s24: CGFloat = 24
    public static let s32: CGFloat = 32
    public static let s48: CGFloat = 48

    public static let rSmall: CGFloat = 10
    public static let rMedium: CGFloat = 18

    public static let gutter: CGFloat = 16
    public static let touchMin: CGFloat = 44
    public static let ctaHeight: CGFloat = 46

    // Scalable SF Pro Rounded tabular typography matching BettleColor/bettleStyle
    public static let metricFont = Font.system(.largeTitle, design: .rounded).weight(.bold).monospacedDigit()
    public static let titleFont = Font.system(.title3, design: .rounded).weight(.bold).monospacedDigit()
    public static let bodyFont = Font.system(.subheadline, design: .rounded).weight(.medium).monospacedDigit()
    public static let bodySemibold = Font.system(.subheadline, design: .rounded).weight(.bold).monospacedDigit()
    public static let metaFont = Font.system(.caption, design: .rounded).weight(.medium).monospacedDigit()
    public static let metaSemibold = Font.system(.caption, design: .rounded).weight(.bold).monospacedDigit()
    public static let eyebrowFont = Font.system(.caption2, design: .rounded).weight(.bold)

    // Neutral surfaces (matching BettleColor 1:1; true black on watchOS OLED)
    public static let bg = adaptive(light: 0xF2F3F6, dark: 0x0A0B0E, watch: 0x000000)
    public static let card = adaptive(light: 0xFFFFFF, dark: 0x16181E, watch: 0x14161B)
    public static let surface = adaptive(light: 0xEAECEF, dark: 0x20232C, watch: 0x1D2028)
    public static let ink = adaptive(light: 0x111318, dark: 0xF5F6FA, watch: 0xF5F6FA)
    public static let ink2 = adaptive(light: 0x525866, dark: 0xA0A7B5, watch: 0xA0A7B5)
    public static let ink3 = adaptive(light: 0x6C7382, dark: 0x868E9E, watch: 0x868E9E)
    public static let line = adaptive(light: 0xE2E5EC, dark: 0x2A2E3A, watch: 0x2A2E3A)

    // Inverted CTA pair
    public static let invertedFill = adaptive(light: 0x111318, dark: 0xF5F6FA, watch: 0x242833)
    public static let invertedInk = adaptive(light: 0xFFFFFF, dark: 0x0B0C0F, watch: 0xF5F6FA)

    // Calibrated Ember CTA & Badge pairs (WCAG AA >= 5.2:1 Light & Dark)
    public static let tint = adaptive(light: 0xC43E08, dark: 0xFF7B42, watch: 0xFF7B42)
    public static let tintInk = adaptive(light: 0xFFFFFF, dark: 0x111318, watch: 0x111318)
    public static let emberBadgeBg = adaptive(light: 0xFDECE4, dark: 0x2F1B12, watch: 0x2F1B12)
    public static let emberBadgeInk = adaptive(light: 0xA63205, dark: 0xFF8F5C, watch: 0xFF8F5C)

    // Semantic Safe / Holding
    public static let ok = adaptive(light: 0x0D7A48, dark: 0x3BD686, watch: 0x3BD686)
    public static let safeBadgeBg = adaptive(light: 0xE7F6EE, dark: 0x162C22, watch: 0x162C22)
    public static let safeBadgeInk = adaptive(light: 0x0C6E40, dark: 0x5AE29B, watch: 0x5AE29B)

    // Semantic Warning
    public static let warn = adaptive(light: 0x9A5200, dark: 0xFFB838, watch: 0xFFB838)
    public static let warnBadgeBg = adaptive(light: 0xFFF3DE, dark: 0x2F2413, watch: 0x2F2413)
    public static let warnBadgeInk = adaptive(light: 0x8A4B00, dark: 0xFFC555, watch: 0xFFC555)

    // Semantic Danger (always paired with crisp white foreground!)
    public static let err = adaptive(light: 0xC8281E, dark: 0xD93025, watch: 0xD93025)
    public static let errInk = Color.white
    public static let dangerBadgeBg = adaptive(light: 0xFEECEB, dark: 0x331919, watch: 0x331919)
    public static let dangerBadgeInk = adaptive(light: 0xB42318, dark: 0xFF7B72, watch: 0xFF7B72)

    public static func phaseColor(_ phase: KettlePhase) -> Color {
        switch phase {
        case .off: return ink2
        case .connecting, .stopping: return ink
        case .heating: return tint
        case .holding: return ok
        case .cycling, .lifted: return warn
        case .shutoff, .dryBoil, .offline: return err
        }
    }

    public static func badgePair(for phase: KettlePhase, blockingSafety: Bool = false) -> (bg: Color, fg: Color) {
        if blockingSafety { return (dangerBadgeBg, dangerBadgeInk) }
        switch phase {
        case .heating: return (emberBadgeBg, emberBadgeInk)
        case .holding: return (safeBadgeBg, safeBadgeInk)
        case .cycling, .lifted: return (warnBadgeBg, warnBadgeInk)
        case .shutoff, .dryBoil, .offline: return (dangerBadgeBg, dangerBadgeInk)
        case .off, .connecting, .stopping: return (surface, ink2)
        }
    }

    private static func adaptive(light: UInt32, dark: UInt32, watch: UInt32? = nil) -> Color {
        #if os(iOS)
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: 1.0
            )
        })
        #else
        let hex = watch ?? dark
        return Color(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
        #endif
    }
}

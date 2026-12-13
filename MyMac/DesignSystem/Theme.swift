import AppKit
import SwiftUI

/// My Mac's look: quiet neutral surfaces, one blue accent, and clear Safe / Check first / Risky colors.
/// Every color adapts to light and dark mode.
enum Theme {
    // MARK: Accent

    /// Primary actions, selection and links. The only brand color.
    static let accent = Color.dynamic(light: 0x2563EB, dark: 0x5B8DEF)

    // MARK: Surfaces

    static let background = Color.dynamic(light: 0xF7F7F8, dark: 0x141416)
    static let sidebar = Color.dynamic(light: 0xEFEFF1, dark: 0x1A1A1D)
    static let card = Color.dynamic(light: 0xFFFFFF, dark: 0x1D1D21)
    static let cardHover = Color.dynamic(light: 0xF3F3F5, dark: 0x27272C)
    static let inset = Color.dynamic(light: 0xEEEEF0, dark: 0x101012)
    static let stroke = Color.dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.08)
    static let strongStroke = Color.dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.14, darkAlpha: 0.16)

    // MARK: Text

    static let textPrimary = Color.primary
    static let textSecondary = Color.dynamic(light: 0x5C5C66, dark: 0xA4A4AE)
    static let textTertiary = Color.dynamic(light: 0x85858F, dark: 0x77777F)

    // MARK: Meaning

    static let safe = Color.dynamic(light: 0x12875A, dark: 0x3FCB8B)
    static let caution = Color.dynamic(light: 0xB56A00, dark: 0xF2B441)
    static let danger = Color.dynamic(light: 0xD3363C, dark: 0xF4696F)
    static let info = accent
    static let activity = Color.dynamic(light: 0x0E7C99, dark: 0x3CC3DD)

    static func pressureColor(_ level: Int) -> Color {
        level >= 4 ? danger : level >= 2 ? caution : safe
    }
    /// How full memory is, in everyday words.
    static func pressureLabel(_ level: Int) -> String {
        level >= 4 ? "Very full" : level >= 2 ? "Getting full" : "Healthy"
    }

    // MARK: Shape and spacing

    static let radius: CGFloat = 14
    static let rowRadius: CGFloat = 10
    /// Every text button and field is this tall, so controls side by side always line up.
    static let controlHeight: CGFloat = 30
    static let controlRadius: CGFloat = 8
    /// Space between the window edge and a page's content.
    static let margin: CGFloat = 28

    // MARK: Type

    static func number(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
    static let largeTitle = Font.system(size: 24, weight: .bold)
    static let title = Font.system(size: 18, weight: .semibold)
    static let headline = Font.system(size: 13, weight: .semibold)
    static let body = Font.system(size: 13)
    static let caption = Font.system(size: 11.5)

    // MARK: Categories

    /// Each category keeps one color everywhere: lists, charts and confirmations.
    static func color(forCategory id: String) -> Color {
        switch id {
        case "docker": return .dynamic(light: 0x1D7FD0, dark: 0x4BA8F5)
        case "package-caches": return .dynamic(light: 0xD3484D, dark: 0xF47378)
        case "node-modules": return .dynamic(light: 0x2A8C51, dark: 0x4CC47A)
        case "xcode": return .dynamic(light: 0x4656D6, dark: 0x8291F5)
        case "android": return .dynamic(light: 0x0D8B7D, dark: 0x2EC4B2)
        case "other": return .dynamic(light: 0x8244B8, dark: 0xB47EF0)
        case "system-data": return .dynamic(light: 0xCF5C08, dark: 0xFA8D47)
        default: return .dynamic(light: 0x667085, dark: 0x98A2B3)
        }
    }

    static func color(forStorage kind: StorageKind) -> Color {
        switch kind {
        case .applications: return .dynamic(light: 0xD3484D, dark: 0xF47378)
        case .documents: return .dynamic(light: 0xCF5C08, dark: 0xFA8D47)
        case .downloads: return .dynamic(light: 0x0D8B7D, dark: 0x2EC4B2)
        case .media: return .dynamic(light: 0xC23A8E, dark: 0xEC74BE)
        case .developer: return .dynamic(light: 0x4656D6, dark: 0x8291F5)
        case .appData: return .dynamic(light: 0x8244B8, dark: 0xB47EF0)
        case .caches: return .dynamic(light: 0xB58900, dark: 0xF2C94C)
        case .docker: return .dynamic(light: 0x1D7FD0, dark: 0x4BA8F5)
        case .system: return .dynamic(light: 0x667085, dark: 0x98A2B3)
        }
    }
}

extension Color {
    /// A color that switches with the system appearance.
    static func dynamic(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight])
            let isDark = match == .darkAqua || match == .vibrantDark
            let hex = isDark ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                           green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255,
                           alpha: isDark ? darkAlpha : lightAlpha)
        })
    }
}

extension RiskLevel {
    var color: Color {
        switch self {
        case .safe: return Theme.safe
        case .caution: return Theme.caution
        case .danger: return Theme.danger
        }
    }

    /// What the label means, for tooltips.
    var explanation: String {
        switch self {
        case .safe: return "Safe to remove. It is rebuilt or downloaded again when needed."
        case .caution: return "Check first. You may want to keep this."
        case .danger: return "Risky. Removing this loses data that can't be rebuilt."
        }
    }
}

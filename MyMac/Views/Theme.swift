import AppKit
import SwiftUI

/// My Mac's look: calm graphite surfaces, one electric-indigo accent, and clear Safe / Caution / Danger colors.
/// Every color adapts to light and dark mode.
enum Theme {
    // MARK: Brand

    /// Primary actions, selection and links.
    static let accent = Color.dynamic(light: 0x4C63F5, dark: 0x6E85FF)
    /// Second stop of the brand gradient.
    static let accentAlt = Color.dynamic(light: 0x8B5CF6, dark: 0xA07BFF)
    static let accentGradient = LinearGradient(colors: [accent, accentAlt],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)

    // MARK: Surfaces

    static let background = Color.dynamic(light: 0xF5F6FA, dark: 0x0F1116)
    static let sidebar = Color.dynamic(light: 0xECEEF4, dark: 0x14171E)
    static let card = Color.dynamic(light: 0xFFFFFF, dark: 0x1A1E27)
    static let cardHover = Color.dynamic(light: 0xF1F3F9, dark: 0x212633)
    static let inset = Color.dynamic(light: 0xEEF0F5, dark: 0x13161C)
    static let stroke = Color.dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.07, darkAlpha: 0.07)
    static let strongStroke = Color.dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.14, darkAlpha: 0.14)

    // MARK: Text

    static let textPrimary = Color.primary
    static let textSecondary = Color.dynamic(light: 0x5F6779, dark: 0x9AA3B5)
    static let textTertiary = Color.dynamic(light: 0x9097A6, dark: 0x646C7D)

    // MARK: Meaning

    static let safe = Color.dynamic(light: 0x1FA971, dark: 0x3DD68C)
    static let caution = Color.dynamic(light: 0xE08A00, dark: 0xFBBF24)
    static let danger = Color.dynamic(light: 0xE5484D, dark: 0xFF6369)
    static let info = accent

    // MARK: Shape

    static let radius: CGFloat = 12
    static let smallRadius: CGFloat = 8
    /// Every text button and field is this tall, so buttons side by side always line up.
    static let controlHeight: CGFloat = 32
    static let controlRadius: CGFloat = 9

    // MARK: Type

    static func number(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
    static let title = Font.system(size: 22, weight: .bold)
    static let headline = Font.system(size: 13, weight: .semibold)
    static let body = Font.system(size: 13)
    static let caption = Font.system(size: 11)
    static let overline = Font.system(size: 10, weight: .semibold)

    // MARK: Categories

    /// Each category keeps one color everywhere: sidebar, charts, list rows and the menu bar.
    static func color(forCategory id: String) -> Color {
        switch id {
        case "docker": return .dynamic(light: 0x1D8CE0, dark: 0x4BA8F5)
        case "package-caches": return .dynamic(light: 0xE5484D, dark: 0xFF6B70)
        case "node-modules": return .dynamic(light: 0x2F9E5B, dark: 0x4CC47A)
        case "xcode": return .dynamic(light: 0x3E63DD, dark: 0x7B93FF)
        case "android": return .dynamic(light: 0x0F9E8E, dark: 0x2EC4B2)
        case "other": return .dynamic(light: 0x8E4EC6, dark: 0xB47EF0)
        case "system-data": return .dynamic(light: 0xE8670C, dark: 0xFF8A3D)
        case "uninstaller": return .dynamic(light: 0xD6409F, dark: 0xF06BBF)
        default: return .dynamic(light: 0x6E7B91, dark: 0x8C97AB)
        }
    }
}

extension Color {
    /// A color that switches with the system appearance.
    static func dynamic(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight]) == .darkAqua
                || appearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight]) == .vibrantDark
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
}

// MARK: - Surfaces

struct CardBackground: ViewModifier {
    var padding: CGFloat = 14
    var radius: CGFloat = Theme.radius
    var fill: Color = Theme.card

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.stroke))
    }
}

extension View {
    func card(padding: CGFloat = 14, radius: CGFloat = Theme.radius, fill: Color = Theme.card) -> some View {
        modifier(CardBackground(padding: padding, radius: radius, fill: fill))
    }
}

// MARK: - Small pieces

/// A tinted rounded square holding an SF Symbol: the app's icon style.
struct IconChip: View {
    let systemName: String
    let color: Color
    var size: CGFloat = 28
    /// Solid color with a white symbol, for the selected sidebar row.
    var filled = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(filled ? Color.white : color)
            .frame(width: size, height: size)
            .background(filled ? color : color.opacity(0.2),
                        in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }
}

/// A small colored capsule label.
struct Pill: View {
    let text: String
    let color: Color
    var icon: String?

    var body: some View {
        HStack(spacing: 3) {
            if let icon { Image(systemName: icon).font(.system(size: 9, weight: .bold)) }
            Text(text)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 7).padding(.vertical, 2.5)
        .background(color.opacity(0.14), in: Capsule())
        .fixedSize()
    }
}

struct RiskBadge: View {
    let risk: RiskLevel
    var body: some View { Pill(text: risk.label, color: risk.color) }
}

struct SafetyBadge: View {
    let safety: SafetyStatus
    var body: some View {
        Pill(text: safety.isSafe ? "Not in use" : "In use", color: safety.isSafe ? Theme.textSecondary : Theme.danger,
             icon: safety.isSafe ? nil : "lock.fill")
            .help(safety.reason)
    }
}

/// Big title with an optional icon and trailing controls, used at the top of every page.
struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    var icon: String?
    var color: Color = Theme.accent
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if let icon { IconChip(systemName: icon, color: color, size: 40) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.title)
                Text(subtitle).font(Theme.body).foregroundStyle(Theme.textSecondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 14)
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String, icon: String? = nil, color: Color = Theme.accent) {
        self.init(title: title, subtitle: subtitle, icon: icon, color: color) { EmptyView() }
    }
}

/// A number with a label underneath, for summary strips.
struct StatTile: View {
    let label: String
    let value: String
    var color: Color = Theme.textPrimary
    var icon: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }
                Text(label.uppercased()).font(Theme.overline).tracking(0.6)
            }
            .foregroundStyle(Theme.textSecondary)
            Text(value).font(Theme.number(20)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
    }
}

/// A thin horizontal bar split into colored segments.
struct SegmentBar: View {
    struct Segment: Identifiable {
        let id: String
        let value: Double
        let color: Color
    }
    let segments: [Segment]
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let total = max(segments.reduce(0) { $0 + $1.value }, 1)
            let visible = segments.filter { $0.value > 0 }
            let gaps = CGFloat(max(visible.count - 1, 0)) * 2
            HStack(spacing: 2) {
                ForEach(visible) { seg in
                    Capsule().fill(seg.color)
                        .frame(width: max(3, (geo.size.width - gaps) * seg.value / total))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Capsule().fill(Theme.stroke))
        }
        .frame(height: height)
    }
}

/// A simple progress bar in one color.
struct MeterBar: View {
    let fraction: Double
    var color: Color = Theme.accent
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.stroke)
                Capsule().fill(color).frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: height)
    }
}

/// Round checkbox used for selecting rows.
struct CheckCircle: View {
    let isOn: Bool
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(isOn ? Color.clear : Theme.strongStroke, lineWidth: 1.5)
                    .background(Circle().fill(isOn ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.clear)))
                if isOn {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                }
            }
            .frame(width: 18, height: 18)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Buttons

/// Filled gradient button for the main action on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color? = nil
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(height: Theme.controlHeight)
            .background {
                RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                    .fill(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(Theme.accentGradient))
            }
            .shadow(color: (tint ?? Theme.accent).opacity(isEnabled ? 0.3 : 0), radius: 8, y: 3)
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Quiet bordered button for secondary actions.
struct SecondaryButtonStyle: ButtonStyle {
    var tint: Color = Theme.textPrimary
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1).fixedSize()
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 14)
            .frame(height: Theme.controlHeight)
            .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                .fill(hovering || configuration.isPressed ? Theme.cardHover : Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                .strokeBorder(Theme.strongStroke))
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovering = $0 }
    }
}

/// Icon-only button that shows a soft background on hover.
struct GhostIconButtonStyle: ButtonStyle {
    var tint: Color = Theme.textSecondary
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 26, height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(hovering || configuration.isPressed ? tint.opacity(0.14) : .clear))
            .opacity(isEnabled ? 1 : 0.35)
            .onHover { hovering = $0 }
    }
}

// MARK: - Banner

struct Banner: View {
    enum Style { case info, warning, error }
    let style: Style
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?
    var onDismiss: (() -> Void)?

    private var color: Color {
        switch style {
        case .info: return Theme.info
        case .warning: return Theme.caution
        case .error: return Theme.danger
        }
    }
    private var icon: String {
        switch style {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon).foregroundStyle(color).font(.system(size: 16))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Theme.headline)
                Text(message).font(Theme.caption).foregroundStyle(Theme.textSecondary).lineLimit(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(SecondaryButtonStyle(tint: color))
            }
            if let onDismiss {
                Button(action: onDismiss) { Image(systemName: "xmark") }
                    .buttonStyle(GhostIconButtonStyle())
                    .help("Dismiss")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(color.opacity(0.22)))
    }
}

extension CleanerNotice.Kind {
    var bannerStyle: Banner.Style {
        switch self {
        case .info: return .info
        case .warning: return .warning
        case .error: return .error
        }
    }
}

/// Centered message for empty or loading states.
struct EmptyState: View {
    let icon: String
    let title: String
    var message: String?
    var loading = false

    var body: some View {
        VStack(spacing: 10) {
            if loading {
                ProgressView().controlSize(.regular)
            } else {
                Image(systemName: icon).font(.system(size: 30, weight: .light)).foregroundStyle(Theme.textTertiary)
            }
            Text(title).font(Theme.headline).foregroundStyle(Theme.textSecondary)
            if let message {
                Text(message).font(Theme.caption).foregroundStyle(Theme.textTertiary)
                    .multilineTextAlignment(.center).frame(maxWidth: 320)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

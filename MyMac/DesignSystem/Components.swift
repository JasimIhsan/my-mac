import AppKit
import SwiftUI

/// A tinted rounded square holding an SF Symbol: the app's icon style.
struct IconChip: View {
    let systemName: String
    let color: Color
    var size: CGFloat = 28
    /// Solid color with a white symbol.
    var filled = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(filled ? Color.white : color)
            .frame(width: size, height: size)
            .background(filled ? color : color.opacity(0.13),
                        in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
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
        .background(color.opacity(0.13), in: Capsule())
        .fixedSize()
    }
}

struct RiskBadge: View {
    let risk: RiskLevel
    var body: some View { Pill(text: risk.label, color: risk.color).help(risk.explanation) }
}

struct SafetyBadge: View {
    let safety: SafetyStatus
    var body: some View {
        Pill(text: safety.isSafe ? "Not in use" : "In use", color: safety.isSafe ? Theme.textSecondary : Theme.danger,
             icon: safety.isSafe ? nil : "lock.fill")
            .help(safety.reason)
    }
}

/// The top of a page inside a section: one plain sentence about it, and its buttons.
struct PageIntro<Trailing: View>: View {
    let text: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(text).font(Theme.body).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .frame(minHeight: Theme.controlHeight)
        .padding(.horizontal, Theme.margin).padding(.top, 14).padding(.bottom, 14)
    }
}

extension PageIntro where Trailing == EmptyView {
    init(_ text: String) { self.init(text: text) { EmptyView() } }
}

extension PageIntro {
    init(_ text: String, @ViewBuilder trailing: @escaping () -> Trailing) { self.init(text: text, trailing: trailing) }
}

/// The heading above a group of rows or cards.
struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(Theme.headline).foregroundStyle(Theme.textPrimary)
    }
}

/// The pages of a section, as a row of pills under its title.
struct TabPills<Value: Hashable>: View {
    struct Item {
        let value: Value
        let title: String
    }
    let items: [Item]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.value) { item in
                TabPill(title: item.title, selected: item.value == selection) { selection = item.value }
            }
        }
        .padding(3)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .fixedSize()
    }
}

private struct TabPill: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected || hovering ? Theme.textPrimary : Theme.textSecondary)
                .padding(.horizontal, 13).frame(height: 26)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.card)
                            .shadow(color: .black.opacity(0.1), radius: 2, y: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var width: CGFloat? = 220

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(Theme.body)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Theme.textTertiary)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(width: width, height: Theme.controlHeight)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).strokeBorder(Theme.strongStroke))
    }
}

/// A number with a label above it.
struct StatTile: View {
    let label: String
    let value: String
    var color: Color = Theme.textPrimary
    var icon: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }
                Text(label).font(Theme.caption)
            }
            .foregroundStyle(Theme.textSecondary)
            Text(value).font(Theme.number(20)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 14)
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
                    Rectangle().fill(seg.color)
                        .frame(width: max(3, (geo.size.width - gaps) * seg.value / total))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(Theme.stroke)
            .clipShape(Capsule())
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
        .animation(.easeOut(duration: 0.35), value: fraction)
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
                    .background(Circle().fill(isOn ? Theme.accent : .clear))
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
                Image(systemName: icon).font(.system(size: 32, weight: .light)).foregroundStyle(Theme.textTertiary)
            }
            Text(title).font(Theme.headline).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            if let message {
                Text(message).font(Theme.caption).foregroundStyle(Theme.textTertiary)
                    .multilineTextAlignment(.center).frame(maxWidth: 340)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

enum Pasteboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

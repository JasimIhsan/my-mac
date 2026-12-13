import SwiftUI

/// Filled button for the one main action on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent
    var large = false

    func makeBody(configuration: Configuration) -> some View {
        Chrome(configuration: configuration, tint: tint, large: large)
    }

    private struct Chrome: View {
        let configuration: Configuration
        let tint: Color
        let large: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .lineLimit(1)
                .font(.system(size: large ? 14 : 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, large ? 20 : 14)
                .frame(height: large ? 36 : Theme.controlHeight)
                .background(tint, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
                .brightness(hovering && isEnabled ? 0.06 : 0)
                .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

/// Quiet filled button for everything else.
struct SecondaryButtonStyle: ButtonStyle {
    var tint: Color = Theme.textPrimary
    var large = false

    func makeBody(configuration: Configuration) -> some View {
        Chrome(configuration: configuration, tint: tint, large: large)
    }

    private struct Chrome: View {
        let configuration: Configuration
        let tint: Color
        let large: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .lineLimit(1).fixedSize()
                .font(.system(size: large ? 14 : 13, weight: .medium))
                .foregroundStyle(tint)
                .padding(.horizontal, large ? 18 : 12)
                .frame(height: large ? 36 : Theme.controlHeight)
                .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                    .fill(hovering || configuration.isPressed ? Theme.cardHover : Theme.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                    .strokeBorder(Theme.strongStroke))
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// Icon-only button that shows a soft background on hover.
struct GhostIconButtonStyle: ButtonStyle {
    var tint: Color = Theme.textSecondary

    func makeBody(configuration: Configuration) -> some View {
        Chrome(configuration: configuration, tint: tint)
    }

    private struct Chrome: View {
        let configuration: Configuration
        let tint: Color
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hovering || configuration.isPressed ? tint.opacity(0.14) : .clear))
                .opacity(isEnabled ? 1 : 0.35)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// A text link in the accent color.
struct LinkButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(tint)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

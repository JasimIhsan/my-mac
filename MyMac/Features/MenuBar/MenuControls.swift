import SwiftUI

// The menu bar panel's own controls. System pop-up menus don't open reliably from a menu bar panel,
// so lists expand inside it instead.

/// An on/off switch.
struct MenuSwitch: View {
    let label: String
    let isOn: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(isOn ? Theme.accent : Theme.strongStroke)
                .frame(width: 30, height: 18)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(.white).shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                        .frame(width: 14, height: 14).padding(2)
                }
                .contentShape(Rectangle())
                .animation(.easeOut(duration: 0.15), value: isOn)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// Points right when closed and down when open.
struct DisclosureChevron: View {
    let expanded: Bool

    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
            .rotationEffect(.degrees(expanded ? 90 : 0))
            .foregroundStyle(Theme.textTertiary)
    }
}

/// The face of a button that opens a list: the current choice and an arrow.
struct DropdownLabel: View {
    let text: String
    let expanded: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(text).lineLimit(1).fixedSize()
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                .rotationEffect(.degrees(expanded ? 180 : 0))
        }
    }
}

struct DropdownButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Chrome(configuration: configuration)
    }

    private struct Chrome: View {
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            configuration.label
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 7).frame(height: 21)
                .background(shape.fill(hovering || configuration.isPressed ? Theme.cardHover : .clear))
                .overlay(shape.strokeBorder(Theme.strongStroke))
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}

/// One choice in an open list.
struct MenuOptionStyle: ButtonStyle {
    var selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        Chrome(configuration: configuration, selected: selected)
    }

    private struct Chrome: View {
        let configuration: Configuration
        let selected: Bool
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            configuration.label
                .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.accent : Theme.textPrimary)
                .padding(.horizontal, 8).frame(height: 24)
                .background(shape.fill(selected ? Theme.accent.opacity(0.13)
                                                : hovering || configuration.isPressed ? Theme.cardHover : .clear))
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}

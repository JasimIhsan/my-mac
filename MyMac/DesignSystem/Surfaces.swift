import SwiftUI

struct CardBackground: ViewModifier {
    var padding: CGFloat
    var radius: CGFloat
    var fill: Color

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.stroke))
    }
}

/// One row of a list: highlighted on hover, tinted when selected.
struct RowBackground: ViewModifier {
    var selected: Bool
    var vertical: CGFloat
    @State private var hovering = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
        content
            .padding(.horizontal, 12).padding(.vertical, vertical)
            .background(shape.fill(selected ? Theme.accent.opacity(0.09) : (hovering ? Theme.cardHover : Theme.card)))
            .overlay(shape.strokeBorder(selected ? Theme.accent.opacity(0.4) : Theme.stroke))
            .onHover { hovering = $0 }
    }
}

/// A card you can click: lifts slightly on hover.
struct CardButtonStyle: ButtonStyle {
    var padding: CGFloat = 16

    func makeBody(configuration: Configuration) -> some View {
        Chrome(configuration: configuration, padding: padding)
    }

    private struct Chrome: View {
        let configuration: Configuration
        let padding: CGFloat
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            configuration.label
                .padding(padding)
                .background(shape.fill(hovering ? Theme.cardHover : Theme.card))
                .overlay(shape.strokeBorder(hovering ? Theme.strongStroke : Theme.stroke))
                .scaleEffect(configuration.isPressed ? 0.99 : 1)
                .contentShape(shape)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

extension View {
    func card(padding: CGFloat = 16, radius: CGFloat = Theme.radius, fill: Color = Theme.card) -> some View {
        modifier(CardBackground(padding: padding, radius: radius, fill: fill))
    }

    func rowCard(selected: Bool = false, vertical: CGFloat = 10) -> some View {
        modifier(RowBackground(selected: selected, vertical: vertical))
    }

    /// The floating bar at the bottom of a page that acts on the current selection.
    func floatingBar() -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
        return padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: shape)
            .overlay(shape.strokeBorder(Theme.strongStroke))
            .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
            .padding(.horizontal, Theme.margin - 8).padding(.bottom, 14).padding(.top, 6)
    }
}

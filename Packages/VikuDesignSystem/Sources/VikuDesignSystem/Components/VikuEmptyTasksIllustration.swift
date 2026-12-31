import SwiftUI

/// Decorative artwork for empty task lists: three placeholder task cards, drawn
/// with dotted outlines and a skeleton title, tilted in alternating directions like a loose stack.
/// Hidden from VoiceOver, so the surrounding text must carry the meaning.
public struct VikuEmptyTasksIllustration: View {
    private struct Card: Identifiable {
        let id: Int
        /// Negative raises the trailing edge, positive lowers it.
        let tilt: Double
        let offset: CGFloat
        let titleWidth: CGFloat
        let opacity: Double
    }

    private static let cards = [
        Card(id: 0, tilt: -4, offset: -6, titleWidth: 80, opacity: 1),
        Card(id: 1, tilt: 3, offset: 8, titleWidth: 56, opacity: 0.75),
        Card(id: 2, tilt: -3, offset: -2, titleWidth: 68, opacity: 0.5),
    ]

    @Environment(\.vikuPalette) private var palette

    public init() {}

    public var body: some View {
        VStack(spacing: -VikuSpacing.xxs) {
            ForEach(Self.cards) { card in
                placeholderCard(card)
                    .rotationEffect(.degrees(card.tilt))
                    .offset(x: card.offset)
                    // The first card sits on top of the stack.
                    .zIndex(-Double(card.id))
            }
        }
        // Rotation doesn't grow the layout, so leave room for the raised corners.
        .padding(.vertical, VikuSpacing.sm)
        .accessibilityHidden(true)
    }

    private func placeholderCard(_ card: Card) -> some View {
        let outline = palette.textTertiary.opacity(card.opacity)
        let shape = RoundedRectangle(cornerRadius: VikuRadius.md, style: .continuous)
        return HStack(spacing: VikuSpacing.sm + VikuSpacing.xxs) {
            Circle()
                .strokeBorder(outline, style: StrokeStyle(lineWidth: 1.25, lineCap: .round, dash: [1.5, 2.97]))
                .frame(width: 24, height: 24)
            Capsule()
                .fill(palette.textTertiary.opacity(card.opacity * 0.3))
                .frame(width: card.titleWidth, height: 8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, VikuSpacing.md)
        .frame(width: 160, height: 52)
        // Opaque, so each card hides the outline of the one below it.
        .background(palette.pageBackground, in: shape)
        .overlay {
            shape.strokeBorder(outline, style: StrokeStyle(lineWidth: 1.25, lineCap: .round, dash: [1.5, 3]))
        }
    }
}

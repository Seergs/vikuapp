import SwiftUI
import VikuDesignSystem

/// Shrinks and fades a part of the confirmation screen as the app takes over.
struct OnboardingFarewell: ViewModifier {
    let isLeaving: Bool

    func body(content: Content) -> some View {
        content
            .animation(.easeOut(duration: 0.3)) { view in
                view
                    .scaleEffect(isLeaving ? 0.85 : 1)
                    .opacity(isLeaving ? 0 : 1)
            }
    }
}

/// A card background that can grow past the card until it fills the screen and
/// takes the color of the page behind it.
struct OnboardingGrowingSurface: View {
    /// Fills the screen by the time the first screen shows.
    static let growth = Animation.timingCurve(0.3, 0, 0, 1, duration: 0.4)

    let isGrown: Bool
    let screenSize: CGSize

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        GeometryReader { proxy in
            let card = proxy.frame(in: .global)
            RoundedRectangle(cornerRadius: isGrown ? 0 : VikuRadius.md)
                .fill(isGrown ? palette.pageBackground : palette.cardBackground)
                .frame(
                    width: isGrown ? screenSize.width : card.width,
                    height: isGrown ? screenSize.height : card.height,
                )
                .offset(x: isGrown ? -card.minX : 0, y: isGrown ? -card.minY : 0)
        }
    }
}

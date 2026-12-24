import SwiftUI
import VikuDesignSystem

struct OnboardingGlowBackground: View {
    var isLit = true

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        ZStack(alignment: .top) {
            palette.pageBackground

            EllipticalGradient(
                stops: [
                    .init(color: palette.brand.opacity(0.28), location: 0),
                    .init(color: palette.brand.opacity(0.11), location: 0.42),
                    .init(color: palette.brand.opacity(0.03), location: 0.72),
                    .init(color: palette.brand.opacity(0), location: 1),
                ],
                center: UnitPoint(x: 0.33, y: 0),
                startRadiusFraction: 0,
                endRadiusFraction: 1,
            )
            .frame(height: 280)
            .modifier(OnboardingEntrance(isShown: isLit, style: .fade(duration: 1.1), delay: 0))
            .accessibilityHidden(true)
        }
        .ignoresSafeArea()
    }
}

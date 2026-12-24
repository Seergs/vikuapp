import SwiftUI
import VikuDesignSystem
import VikunjaCore

struct OnboardingPrimaryButton: View {
    let title: Text
    var isLoading = false
    var haptic: HapticStyle = .light
    let action: () -> Void

    @Environment(\.vikuPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    @State private var tapCount = 0

    var body: some View {
        Button {
            tapCount += 1
            action()
        } label: {
            HStack(spacing: VikuSpacing.sm) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(palette.brandForeground)
                        .accessibilityHidden(true)
                }
                title
                    .multilineTextAlignment(.center)
            }
            .font(VikuFont.headline)
            .foregroundStyle(palette.brandForeground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, VikuSpacing.sm + VikuSpacing.xs)
        }
        .vikuHaptic(haptic, trigger: tapCount)
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(palette.brand)
        .background {
            if !isEnabled {
                Capsule().fill(palette.pageBackground)
            }
        }
        .padding(.horizontal, VikuSpacing.lg)
        .padding(.vertical, VikuSpacing.sm)
    }
}

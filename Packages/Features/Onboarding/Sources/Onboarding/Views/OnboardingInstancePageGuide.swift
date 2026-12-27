import SwiftUI
import VikuDesignSystem

/// Explains what happens when signing in on the server's own page.
struct OnboardingInstancePageGuide: View {
    @Environment(\.vikuPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.lg) {
            VStack(alignment: .leading, spacing: VikuSpacing.md) {
                step(icon: "globe", Text("Your server’s page opens", bundle: .module))
                step(
                    icon: "key",
                    Text("You sign in as usual: password, Authentik, or two-step code", bundle: .module),
                )
                step(icon: "checkmark", Text("You authorize Viku and come back here", bundle: .module))
            }

            HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.xs) {
                Image(systemName: "lock")
                    .accessibilityHidden(true)
                Text("Viku never sees your password.", bundle: .module)
            }
            .font(VikuFont.footnote)
            .foregroundStyle(palette.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func step(icon: String, _ text: Text) -> some View {
        HStack(spacing: VikuSpacing.sm + VikuSpacing.xs) {
            Image(systemName: icon)
                .font(VikuFont.subheadline.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(palette.textSecondary)
                .frame(width: VikuSpacing.lg + VikuSpacing.md, height: VikuSpacing.lg + VikuSpacing.md)
                .background(palette.textSecondary.opacity(0.08), in: Circle())
                .accessibilityHidden(true)

            text
                .font(VikuFont.body)
                .foregroundStyle(palette.textPrimary)
        }
    }
}

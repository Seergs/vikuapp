import SwiftUI
import VikuDesignSystem
import VikuUI

struct OnboardingHostChip: View {
    let host: String

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        Label {
            Text(verbatim: host)
        } icon: {
            Image(systemName: "checkmark.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(palette.pageBackground, palette.semanticSuccess)
                .accessibilityHidden(true)
        }
        .font(VikuFont.footnote.weight(.semibold))
        .foregroundStyle(palette.semanticSuccessText)
        .padding(.horizontal, VikuSpacing.md)
        .padding(.vertical, VikuSpacing.sm)
        .background(palette.semanticSuccess.opacity(0.14), in: Capsule())
    }
}

struct OnboardingAuthErrorCard: View {
    let title: String
    var detail: String?
    var severity: VikuAuthFeedbackSeverity = .error

    var body: some View {
        VikuAuthFeedbackCard(
            title: title, detail: detail, severity: severity,
            accessibilityIdentifier: "onboarding.signInError",
        )
    }
}

struct OnboardingAPITokenWarningCard: View {
    @Environment(\.vikuPalette) private var palette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(VikuColor.Semantic.warningText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: VikuSpacing.xs) {
                Text("Not the recommended option", bundle: .module)
                    .bold()
                    .foregroundStyle(palette.textPrimary)
                Text(
                    // swiftlint:disable:next line_length
                    "A token’s permissions are set when you create it. If a Viku update needs more permissions, some features may stop working until you create a new token in Vikunja.",
                    bundle: .module,
                )
                .foregroundStyle(palette.textSecondary)
            }
        }
        .font(VikuFont.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(VikuSpacing.md)
        .background { VikuAuthFeedbackBackdrop(severity: .warning) }
    }
}

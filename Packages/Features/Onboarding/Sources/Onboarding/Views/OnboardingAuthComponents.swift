import SwiftUI
import VikuDesignSystem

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
    enum Severity {
        case error
        case warning
    }

    let title: String
    var detail: String?
    var severity: Severity = .error

    @Environment(\.vikuPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.sm) {
            Image(systemName: severity == .error ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(severity == .error ? palette.semanticDangerText : VikuColor.Semantic.warningText)
                .accessibilityHidden(true)
            Text(message)
                .foregroundStyle(palette.textPrimary)
        }
        .font(VikuFont.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(VikuSpacing.md)
        .background {
            switch severity {
            case .error: OnboardingErrorBackdrop()
            case .warning: OnboardingWarningBackdrop()
            }
        }
        .accessibilityIdentifier("onboarding.signInError")
        .transition(reduceMotion ? .opacity : .offset(y: VikuSpacing.xs).combined(with: .opacity))
    }

    private var message: AttributedString {
        var message = AttributedString(title)
        message.inlinePresentationIntent = .stronglyEmphasized
        if let detail {
            message.append(AttributedString(" " + detail))
        }
        return message
    }
}

struct OnboardingErrorBackdrop: View {
    @Environment(\.vikuPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: VikuRadius.md)
        shape.fill(palette.cardBackground)
            .overlay {
                shape.fill(palette.semanticDanger.opacity(colorScheme == .dark ? 0.26 : 0.09))
            }
    }
}

struct OnboardingWarningBackdrop: View {
    @Environment(\.vikuPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: VikuRadius.md)
        shape.fill(palette.cardBackground)
            .overlay {
                shape.fill(VikuColor.Semantic.warningText.opacity(colorScheme == .dark ? 0.16 : 0.09))
            }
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
        .background { OnboardingWarningBackdrop() }
    }
}

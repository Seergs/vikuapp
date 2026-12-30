import SwiftUI
import VikuDesignSystem

public enum VikuAuthFeedbackSeverity {
    case error
    case warning
}

public struct VikuAuthFeedbackCard<Actions: View>: View {
    let title: String
    let detail: String?
    let severity: VikuAuthFeedbackSeverity
    let accessibilityIdentifier: String
    let actions: Actions

    @Environment(\.vikuPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        title: String,
        detail: String? = nil,
        severity: VikuAuthFeedbackSeverity = .error,
        accessibilityIdentifier: String = "auth.feedback",
        @ViewBuilder actions: () -> Actions,
    ) {
        self.title = title
        self.detail = detail
        self.severity = severity
        self.accessibilityIdentifier = accessibilityIdentifier
        self.actions = actions()
    }

    public init(
        title: String,
        detail: String? = nil,
        severity: VikuAuthFeedbackSeverity = .error,
        accessibilityIdentifier: String = "auth.feedback",
    ) where Actions == EmptyView {
        self.init(title: title, detail: detail, severity: severity, accessibilityIdentifier: accessibilityIdentifier) {
            EmptyView()
        }
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.sm) {
            Image(systemName: severity == .error ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(severity == .error ? palette.semanticDangerText : VikuColor.Semantic.warningText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: VikuSpacing.sm) {
                Text(message)
                    .foregroundStyle(palette.textPrimary)
                    .accessibilityIdentifier(accessibilityIdentifier)
                actions
            }
        }
        .font(VikuFont.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(VikuSpacing.md)
        .background { VikuAuthFeedbackBackdrop(severity: severity) }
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

public struct VikuAuthFeedbackBackdrop: View {
    let severity: VikuAuthFeedbackSeverity

    @Environment(\.vikuPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    public init(severity: VikuAuthFeedbackSeverity) {
        self.severity = severity
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: VikuRadius.md)
        let tint = severity == .error ? palette.semanticDanger : VikuColor.Semantic.warningText
        let opacity = colorScheme == .dark ? (severity == .error ? 0.26 : 0.16) : 0.09
        shape.fill(palette.cardBackground)
            .overlay { shape.fill(tint.opacity(opacity)) }
    }
}

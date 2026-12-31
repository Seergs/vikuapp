import SwiftUI
import VikuDesignSystem

/// The empty state for a list of tasks: the placeholder-cards artwork, a title,
/// and a message kept to a narrow column. Errors and other statuses use
/// `VikuStatusView`.
public struct VikuEmptyTasksView: View {
    private let title: String
    private let message: String

    @Environment(\.vikuPalette) private var palette
    /// Grows with the text so larger sizes keep a readable line length.
    @ScaledMetric(relativeTo: .subheadline) private var messageMaxWidth: CGFloat = 260

    public init(title: String, message: String) {
        self.title = title
        self.message = message
    }

    public var body: some View {
        VStack(spacing: VikuSpacing.sm) {
            VikuEmptyTasksIllustration()
                .padding(.bottom, VikuSpacing.md)

            Text(verbatim: title)
                .font(VikuFont.title3)
                .fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)

            Text(verbatim: message)
                .font(VikuFont.subheadline)
                .foregroundStyle(palette.textSecondary)
                .frame(maxWidth: messageMaxWidth)
        }
        .multilineTextAlignment(.center)
        .padding(VikuSpacing.lg)
        .frame(maxWidth: .infinity)
    }
}

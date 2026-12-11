import SwiftUI
import VikuDesignSystem

/// Tells a person this task has another version on the server and opens the
/// resolution sheet. Amber in every theme, see `VikuColor.ConflictBanner`.
struct TaskConflictBanner: View {
    let message: String
    let onReview: () -> Void

    private typealias Colors = VikuColor.ConflictBanner

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: VikuRadius.lg, style: .continuous)
        HStack(alignment: .center, spacing: VikuSpacing.sm) {
            // Mirrored so the top arrow points right, as in the design.
            Image(systemName: "arrow.left.arrow.right")
                .font(VikuFont.footnote.weight(.semibold))
                .scaleEffect(x: -1)
                .padding(.trailing, VikuSpacing.xs)
                .foregroundStyle(Colors.icon)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
                Text("There's another version in Vikunja", bundle: .module)
                    .font(VikuFont.subheadline.weight(.semibold))
                    .foregroundStyle(Colors.title)
                Text(verbatim: message)
                    .font(VikuFont.footnote)
                    .foregroundStyle(Colors.message)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onReview) {
                Text("Review", bundle: .module)
                    .font(VikuFont.subheadline.weight(.semibold))
                    .foregroundStyle(Colors.actionText)
                    .padding(.horizontal, VikuSpacing.md)
                    .padding(.vertical, VikuSpacing.sm)
                    .background(Colors.actionGradient, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("taskDetail.reviewConflict")
        }
        .padding(VikuSpacing.md)
        .background(Colors.background, in: shape)
        .overlay { shape.strokeBorder(Colors.border, lineWidth: 0.5) }
        .accessibilityElement(children: .combine)
    }
}

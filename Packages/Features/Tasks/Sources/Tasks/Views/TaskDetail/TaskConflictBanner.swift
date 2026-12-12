import SwiftUI
import VikuDesignSystem

/// Explains which task edits need review and opens the resolution sheet.
struct TaskConflictBanner: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let onReview: () -> Void

    private typealias Colors = VikuColor.ConflictBanner

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: VikuRadius.lg, style: .continuous)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: VikuSpacing.sm))
            : AnyLayout(HStackLayout(alignment: .center, spacing: VikuSpacing.sm))
        layout {
            HStack(alignment: .center, spacing: VikuSpacing.sm) {
                // Mirrored so the top arrow points right, as in the design.
                Image(systemName: "arrow.left.arrow.right")
                    .font(VikuFont.footnote.weight(.semibold))
                    .scaleEffect(x: -1)
                    .padding(.trailing, VikuSpacing.xs)
                    .foregroundStyle(Colors.icon)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
                    Text("This task has conflicting changes", bundle: .module)
                        .font(VikuFont.subheadline.weight(.semibold))
                        .foregroundStyle(Colors.title)
                    Text("You're seeing the Vikunja version. Your changes are still saved.", bundle: .module)
                        .font(VikuFont.footnote)
                        .foregroundStyle(Colors.message)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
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
    }
}

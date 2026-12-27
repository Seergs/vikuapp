import SwiftUI
import VikuDesignSystem
import VikunjaCore

/// One selectable version in a conflict: the person's change or the server's.
struct ConflictOptionCard<Value: View>: View {
    let side: TaskConflictSide
    let isSelected: Bool
    let onSelect: () -> Void
    @ViewBuilder let value: Value

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: VikuRadius.lg, style: .continuous)
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: VikuSpacing.sm) {
                VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
                    HStack(spacing: VikuSpacing.xs) {
                        Image(systemName: side == .local ? "iphone" : "cloud")
                            .imageScale(.small)
                            .accessibilityHidden(true)
                        Text(side == .local ? "Your change" : "On the server", bundle: .module)
                    }
                    .font(VikuFont.caption)
                    .foregroundStyle(palette.textSecondary)
                    value
                        .font(VikuFont.body)
                        .foregroundStyle(palette.textPrimary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(VikuFont.title2)
                    .foregroundStyle(isSelected ? palette.brand : palette.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(VikuSpacing.md)
            .background(palette.cardBackground, in: shape)
            .overlay {
                shape.strokeBorder(isSelected ? palette.brand : Color.clear, lineWidth: 2)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

import SwiftUI
import TipKit
import VikuDesignSystem

struct TodayFavoritesTip: Tip {
    let onHide: @MainActor @Sendable () -> Void

    var title: Text {
        Text("Your favorite tasks appear here", bundle: .module)
    }

    var message: Text? {
        Text("Your pending favorites appear here, even without a due date.", bundle: .module)
    }

    var image: Image? {
        Image(systemName: "star.fill")
    }

    var options: [any TipOption] {
        [Tips.MaxDisplayCount(1)]
    }

    var actions: [Tips.Action] {
        Tips.Action(perform: onHide) { Text("Hide from Today", bundle: .module) }
    }
}

struct TodayFavoritesTipStyle: TipViewStyle {
    @Environment(\.vikuPalette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.sm) {
            configuration.image?
                .font(VikuFont.footnote)
                .foregroundStyle(VikuColor.ProjectBadge.favorite)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: VikuSpacing.xs) {
                configuration.title?
                    .font(VikuFont.subheadline.weight(.semibold))
                    .foregroundStyle(palette.textPrimary)
                configuration.message?
                    .font(VikuFont.footnote)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(configuration.actions) { action in
                    Button {
                        configuration.tip.invalidate(reason: .actionPerformed)
                        action.handler()
                    } label: {
                        action.label()
                            .font(VikuFont.footnote.weight(.medium))
                            .foregroundStyle(palette.brand)
                            .padding(.vertical, VikuSpacing.sm)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                configuration.tip.invalidate(reason: .tipClosed)
            } label: {
                Image(systemName: "xmark")
                    .font(VikuFont.caption.weight(.semibold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(minWidth: VikuSpacing.xl, minHeight: VikuSpacing.xl)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Dismiss tip", bundle: .module))
        }
        .padding(.top, VikuSpacing.sm)
        .padding(.leading, VikuSpacing.md)
        .padding(.trailing, VikuSpacing.xs)
        .padding(.bottom, VikuSpacing.xs)
        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: VikuRadius.md))
        .padding(.top, VikuSpacing.md)
    }
}

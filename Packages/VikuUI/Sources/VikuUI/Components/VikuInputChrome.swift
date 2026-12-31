import SwiftUI
import VikuDesignSystem

public extension View {
    func vikuInputChrome(isFocused: Bool, hasError: Bool, showsOuterBorder: Bool = true) -> some View {
        modifier(VikuInputChrome(isFocused: isFocused, hasError: hasError, showsOuterBorder: showsOuterBorder))
    }
}

private struct VikuInputChrome: ViewModifier {
    let isFocused: Bool
    let hasError: Bool
    let showsOuterBorder: Bool

    @Environment(\.vikuPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: VikuRadius.md)
        let hasFocusBorder = isFocused && !hasError
        content
            .background(colorScheme == .light ? VikuColor.Surface.lightInput : palette.fieldBackground, in: shape)
            .overlay {
                shape.strokeBorder(borderColor, lineWidth: hasFocusBorder ? VikuSpacing.xxs : 1)
                    .allowsHitTesting(false)
            }
            .overlay {
                if hasFocusBorder, showsOuterBorder {
                    RoundedRectangle(cornerRadius: VikuRadius.md + VikuSpacing.xs)
                        .strokeBorder(palette.brand.opacity(0.26), lineWidth: VikuSpacing.xs)
                        .padding(-VikuSpacing.xs)
                        .allowsHitTesting(false)
                }
            }
    }

    private var borderColor: Color {
        if hasError {
            return palette.semanticDanger
        }
        return isFocused ? palette.brand : palette.inputIdleBorder
    }
}

public extension VikuPalette {
    var inputIdleBorder: Color {
        textTertiary.opacity(0.34)
    }
}

import SwiftUI
import VikuDesignSystem

/// A single labeled input row: label above a rounded field-background box,
/// with an optional trailing icon button (e.g. show/hide the API token) and
/// an optional hint line below.
struct OnboardingField: View {
    let label: String
    var identifier: String?
    @Binding var text: String
    var placeholder: String
    var isSecure: Bool = false
    var hint: String?
    var trailingSystemImage: String?
    var trailingAction: (() -> Void)?
    var verticalPadding = VikuSpacing.sm + VikuSpacing.xxs

    var usesProminentBackground = false
    var hasError = false
    var focus: FocusState<Bool>.Binding?

    @Environment(\.vikuPalette) private var palette
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.xs) {
            Text(verbatim: label)
                .font(VikuFont.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(palette.textSecondary)

            if usesProminentBackground {
                input.onboardingInputChrome(isFocused: inputFocus.wrappedValue, hasError: hasError)
            } else {
                input.background(palette.fieldBackground, in: RoundedRectangle(cornerRadius: VikuRadius.sm))
            }

            if let hint {
                Text(verbatim: hint)
                    .font(VikuFont.caption)
                    .foregroundStyle(palette.textSecondary)
            }
        }
    }

    private var inputFocus: FocusState<Bool>.Binding {
        focus ?? $isFocused
    }

    private var input: some View {
        HStack(spacing: VikuSpacing.sm) {
            Group {
                if isSecure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityIdentifier(identifier ?? label)
            .font(VikuFont.body)
            .focused(inputFocus)
            .tint(palette.brand)

            if let trailingSystemImage, let trailingAction {
                Button(action: trailingAction) {
                    Image(systemName: trailingSystemImage)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, VikuSpacing.md)
        .padding(.vertical, verticalPadding)
    }
}

extension View {
    func onboardingInputChrome(isFocused: Bool, hasError: Bool, showsOuterBorder: Bool = true) -> some View {
        modifier(OnboardingInputChrome(isFocused: isFocused, hasError: hasError, showsOuterBorder: showsOuterBorder))
    }
}

private struct OnboardingInputChrome: ViewModifier {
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
        return isFocused ? palette.brand : palette.onboardingIdleBorder
    }
}

extension VikuPalette {
    var onboardingIdleBorder: Color {
        textTertiary.opacity(0.34)
    }
}

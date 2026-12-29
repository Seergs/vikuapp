import SwiftUI
import VikuDesignSystem

/// A single labeled input row: label above a rounded field-background box,
/// with an optional trailing icon button (e.g. show/hide the API token) and
/// an optional hint line below.
public struct VikuInputField: View {
    let label: String
    var identifier: String?
    @Binding var text: String
    var placeholder: String
    var isSecure: Bool
    var hint: String?
    var trailingSystemImage: String?
    var trailingAction: (() -> Void)?
    var trailingAccessibilityLabel: Text?
    var verticalPadding: CGFloat

    var usesProminentBackground: Bool
    var hasError: Bool
    var focus: FocusState<Bool>.Binding?

    @Environment(\.vikuPalette) private var palette
    @FocusState private var isFocused: Bool

    public init(
        label: String,
        identifier: String? = nil,
        text: Binding<String>,
        placeholder: String,
        isSecure: Bool = false,
        hint: String? = nil,
        trailingSystemImage: String? = nil,
        trailingAction: (() -> Void)? = nil,
        trailingAccessibilityLabel: Text? = nil,
        verticalPadding: CGFloat = VikuSpacing.sm + VikuSpacing.xxs,
        usesProminentBackground: Bool = false,
        hasError: Bool = false,
        focus: FocusState<Bool>.Binding? = nil,
    ) {
        self.label = label
        self.identifier = identifier
        self._text = text
        self.placeholder = placeholder
        self.isSecure = isSecure
        self.hint = hint
        self.trailingSystemImage = trailingSystemImage
        self.trailingAction = trailingAction
        self.trailingAccessibilityLabel = trailingAccessibilityLabel
        self.verticalPadding = verticalPadding
        self.usesProminentBackground = usesProminentBackground
        self.hasError = hasError
        self.focus = focus
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.xs) {
            Text(verbatim: label)
                .font(VikuFont.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(palette.textSecondary)

            if usesProminentBackground {
                input.vikuInputChrome(isFocused: inputFocus.wrappedValue, hasError: hasError)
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
                let button = Button(action: trailingAction) {
                    Image(systemName: trailingSystemImage)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.textTertiary)
                }
                .buttonStyle(.plain)
                if let trailingAccessibilityLabel {
                    button.accessibilityLabel(trailingAccessibilityLabel)
                } else {
                    button
                }
            }
        }
        .padding(.horizontal, VikuSpacing.md)
        .padding(.vertical, verticalPadding)
    }
}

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

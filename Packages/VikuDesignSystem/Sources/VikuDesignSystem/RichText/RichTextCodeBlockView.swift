import SwiftUI

/// A code block that scrolls sideways instead of wrapping. The code shows
/// immediately; its colors fade in once they're ready. Only the color changes,
/// so the layout never moves.
struct RichTextCodeBlockView: View {
    private struct HighlightedCode {
        let request: CodeHighlightRequest
        let code: AttributedString
    }

    private static let colorFadeDuration = 0.2

    private let text: String
    private let request: CodeHighlightRequest?

    @Environment(\.vikuPalette) private var palette
    @State private var highlighted: HighlightedCode?

    init(text: String, language: String?) {
        self.text = text
        self.request = CodeHighlightRequest(code: text, language: language)
    }

    /// Ignores colors computed for an earlier version of the block.
    private var displayedCode: AttributedString {
        guard let request else { return AttributedString(text) }
        if let highlighted, highlighted.request == request {
            return highlighted.code
        }
        return CodeHighlighter.shared.cachedCode(for: request) ?? AttributedString(text)
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(displayedCode)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(Color.primary)
                .contentTransition(.opacity)
                .padding(VikuSpacing.sm)
        }
        .background(
            palette.fieldBackground,
            in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous),
        )
        .task(id: request) { await highlight() }
    }

    private func highlight() async {
        guard let request, highlighted?.request != request else { return }
        let wasCached = CodeHighlighter.shared.cachedCode(for: request) != nil
        guard let code = await CodeHighlighter.shared.highlightedCode(for: request), !Task.isCancelled else { return }
        withAnimation(wasCached ? nil : .easeOut(duration: Self.colorFadeDuration)) {
            highlighted = HighlightedCode(request: request, code: code)
        }
    }
}

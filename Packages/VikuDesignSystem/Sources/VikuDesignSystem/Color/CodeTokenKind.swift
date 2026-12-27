import SwiftUI

/// The kinds of code the app tells apart by color. Raw values match the names
/// `tools/rich-text-editor/src/code-highlighter.js` returns.
public enum CodeTokenKind: String, CaseIterable, Sendable {
    case plain
    case keyword
    case string
    case number
    case comment
    case type
    case function
    case attribute
    case addition
    case deletion

    /// sRGB hex values for light and dark appearance, or `nil` to keep the
    /// text's own color.
    var appearance: (light: UInt32, dark: UInt32)? {
        switch self {
        case .plain: nil
        case .keyword: (0xA8174F, 0xFFA3BE)
        case .string, .addition: (0x0B5A2A, 0xA5E3A0)
        case .number: (0x0A4FA8, 0x9CCBFF)
        case .comment: (0x555B66, 0xB4BCC8)
        case .type: (0x8A3A00, 0xFFC078)
        case .function: (0x5B34B0, 0xD9BCFF)
        case .attribute: (0x0B5768, 0x86DCE8)
        case .deletion: (0x9A1524, 0xFFAAA5)
        }
    }

    /// For code on a surface that is dark in every appearance, like the
    /// description editor's code blocks. `nil` keeps the text's own color.
    public var colorOnDark: Color? {
        appearance.map { Color(hex: $0.dark) }
    }
}

extension VikuColor {
    /// Text color for a kind of code token, or `nil` to keep the text's own
    /// color. Like `textHighlight`, these only follow light and dark
    /// appearance; they stay legible on every theme's `fieldBackground`.
    static func codeToken(_ kind: CodeTokenKind) -> Color? {
        kind.appearance.map { Color.platformAppearance(light: $0.light, dark: $0.dark) }
    }
}

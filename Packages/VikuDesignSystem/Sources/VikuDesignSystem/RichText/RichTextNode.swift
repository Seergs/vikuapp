import Foundation

// The parsed shape of a Vikunja rich-text field (task description, comment
// body). Vikunja stores these as the HTML output of its web editor
// (TipTap/ProseMirror), not Markdown, so `RichText.parse(_:)` turns that HTML
// into this small, renderer-agnostic tree. `RichTextView` walks it to draw
// native SwiftUI; the model itself carries no SwiftUI so it stays unit
// testable.
//
// The covered subset matches what the editor actually emits: paragraphs,
// headings, bold/italic/underline/strikethrough/highlight/inline-code, links,
// bullet/ordered lists, task lists (optionally interactive checkboxes),
// blockquotes, code blocks, horizontal rules, images and tables. Anything
// outside that (embeds) is reduced to its text content rather than dropped.

/// One contiguous span of inline text sharing the same styling and link.
public struct RichTextRun: Equatable, Sendable {
    public var text: String
    public var styles: RichTextInlineStyle
    /// The `href` of the enclosing `<a>`, verbatim from the HTML. The renderer
    /// resolves it to a `URL`; kept as a string here so the model stays
    /// Foundation-only and an unparseable href is the renderer's problem.
    public var link: String?

    public init(text: String, styles: RichTextInlineStyle = [], link: String? = nil) {
        self.text = text
        self.styles = styles
        self.link = link
    }
}

/// Inline styling flags that can stack on a single run (bold + italic + link).
public struct RichTextInlineStyle: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let bold = RichTextInlineStyle(rawValue: 1 << 0)
    public static let italic = RichTextInlineStyle(rawValue: 1 << 1)
    public static let strikethrough = RichTextInlineStyle(rawValue: 1 << 2)
    public static let code = RichTextInlineStyle(rawValue: 1 << 3)
    /// `<mark>`, the editor's highlight. Any color the editor stored is
    /// ignored; the renderer uses one highlight color.
    public static let highlight = RichTextInlineStyle(rawValue: 1 << 4)
    public static let underline = RichTextInlineStyle(rawValue: 1 << 5)
}

/// A block-level element. `indirect` because blockquotes and list items nest
/// arbitrary blocks (a quote containing a list, a list item with sub-bullets).
public indirect enum RichTextBlock: Equatable, Sendable {
    case paragraph([RichTextRun])
    /// `level` is clamped to 1...6.
    case heading(level: Int, [RichTextRun])
    case bulletList([RichTextListItem])
    /// `start` is the first item's number (`<ol start="3">` → 3, default 1).
    case orderedList(start: Int, [RichTextListItem])
    case taskList([RichTextTaskItem])
    case blockquote([RichTextBlock])
    /// Raw, unescaped source text. `language` comes from a `language-xxx` class
    /// or `data-language` on the inner `<code>`, when present.
    case codeBlock(text: String, language: String?)
    case thematicBreak
    case image(RichTextImage)
    case table(RichTextTable)
}

/// A `<table>`, as rows of cells. Rows may have different cell counts;
/// `colspan`/`rowspan` are ignored, so every cell takes one column.
public struct RichTextTable: Equatable, Sendable {
    public var rows: [[RichTextTableCell]]

    public init(rows: [[RichTextTableCell]]) {
        self.rows = rows
    }
}

public struct RichTextTableCell: Equatable, Sendable {
    /// `true` for a `<th>`.
    public var isHeader: Bool
    public var content: [RichTextBlock]

    public init(isHeader: Bool = false, content: [RichTextBlock]) {
        self.isHeader = isHeader
        self.content = content
    }
}

/// An embedded `<img>`. TipTap stores an uploaded image as
/// `<img data-src="{attachment URL}" src="#">`, so `source` is `data-src` when
/// present and `src` otherwise, verbatim. Resolving and loading it is the
/// image loader's job; the model only carries the string.
public struct RichTextImage: Equatable, Sendable {
    public var source: String
    /// The `alt` text, `nil` when missing or blank.
    public var alt: String?

    public init(source: String, alt: String? = nil) {
        self.source = source
        self.alt = alt
    }
}

public struct RichTextListItem: Equatable, Sendable {
    public var content: [RichTextBlock]
    public init(content: [RichTextBlock]) {
        self.content = content
    }
}

public struct RichTextTaskItem: Equatable, Sendable {
    /// Token position in the original HTML, valid only for that document.
    public var sourceTokenIndex: Int?
    public var isChecked: Bool
    public var content: [RichTextBlock]
    public init(isChecked: Bool, content: [RichTextBlock], sourceTokenIndex: Int? = nil) {
        self.sourceTokenIndex = sourceTokenIndex
        self.isChecked = isChecked
        self.content = content
    }
}

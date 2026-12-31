import Foundation

/// Editor presentation and lightweight edit notifications; no credentials enter WebKit.
struct TiptapEditorState: Decodable, Equatable {
    let focused: Bool
    let toolbarActive: Bool
    let isEmpty: Bool?
    let formatPanelOpen: Bool
    let hasTextSelection: Bool
    let canLink: Bool
    let editingLink: Bool
    let inTable: Bool
    let hasHeaderRow: Bool
    let active: Set<TiptapFormattingButton>
    let availableCommands: Set<TiptapFormattingButton>
    let availableBlockStyles: Set<TiptapBlockStyle>
    let blockStyle: TiptapBlockStyle?
    let documentID: UUID
    /// Set while the whole selection is inside one code block.
    var codeBlock: CodeBlock?
    var editRevision: Int?
    var editedCaretTop: CGFloat?

    struct CodeBlock: Decodable, Equatable {
        /// A `TiptapCodeLanguage` raw value, any other language already in the
        /// document, or `nil` for plain text.
        let language: String?
    }

    var canUseLists: Bool {
        availableCommands.contains(.bulletList) || availableCommands.contains(.orderedList)
    }

    var isInList: Bool {
        !active.isDisjoint(with: [.bulletList, .orderedList, .taskList])
    }

    enum ToolbarMode {
        case base
        case list
        case codeBlock
        case text
        case table
        case format
    }

    var toolbarMode: ToolbarMode {
        if formatPanelOpen {
            return .format
        }
        // Text styles don't apply to code, even when some of it is selected.
        if codeBlock != nil {
            return .codeBlock
        }
        if hasTextSelection {
            return .text
        }
        if inTable {
            return .table
        }
        return isInList ? .list : .base
    }
}

struct TiptapDocumentSnapshot {
    let revision: Int
    let html: String

    init?(_ value: [String: Any]) {
        guard let revision = value["revision"] as? Int, let html = value["html"] as? String else { return nil }
        self.revision = revision
        self.html = html
    }
}

enum TiptapBlockStyle: Int, Decodable {
    case paragraph = 0
    case heading1
    case heading2
    case heading3
    case heading4
    case heading5
    case heading6
}

enum TiptapFormattingCommand: Equatable {
    case button(TiptapFormattingButton)
    case blockStyle(TiptapBlockStyle)
    /// `nil` turns the block back into plain text without colors.
    case codeLanguage(String?)
    case openFormatPanel
    case closeFormatPanel
    case beginLink
    case finishLink(url: String?, label: String)
    case resumeAfterLink
}

enum TiptapFormattingButton: String, Decodable {
    case bold
    case italic
    case underline
    case strike
    case code
    case bulletList
    case orderedList
    case taskList
    case indent
    case outdent
    case blockquote
    case codeBlock
    case horizontalRule
    case table
    case addRowAfter
    case addColumnAfter
    case addRowBefore
    case addColumnBefore
    case toggleHeaderRow
    case moveRowUp
    case moveRowDown
    case moveColumnLeft
    case moveColumnRight
    case deleteRow
    case deleteColumn
    case deleteTable
    case dismissKeyboard
}

struct TiptapCommandRequest: Equatable {
    let id = UUID()
    let documentID: UUID
    let command: TiptapFormattingCommand
}

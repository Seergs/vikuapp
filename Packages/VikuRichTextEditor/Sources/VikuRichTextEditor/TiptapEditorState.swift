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
    var editRevision: Int?
    var editedCaretTop: CGFloat?

    enum ToolbarMode {
        case base
        case text
        case table
        case format
    }

    var toolbarMode: ToolbarMode {
        if formatPanelOpen {
            return .format
        }
        if hasTextSelection {
            return .text
        }
        return inTable ? .table : .base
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

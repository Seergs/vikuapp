import Foundation

/// Editor presentation and the current HTML draft; no credentials enter WebKit.
struct TiptapEditorState: Decodable, Equatable {
    let focused: Bool
    let isEmpty: Bool?
    let active: [String]
    let blockStyle: TiptapBlockStyle?
    let canUndo: Bool
    let canRedo: Bool
    let documentID: UUID
    var html: String?

    func isEnabled(_ button: TiptapFormattingButton) -> Bool {
        switch button {
        case .undo: canUndo
        case .redo: canRedo
        default: true
        }
    }
}

enum TiptapBlockStyle: Int, CaseIterable, Decodable {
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
}

enum TiptapFormattingButton: String {
    case bold
    case italic
    case underline
    case bulletList
    case orderedList
    case taskList
    case codeBlock
    case table
    case undo
    case redo
    case dismissKeyboard
}

struct TiptapCommandRequest: Equatable {
    let id = UUID()
    let documentID: UUID
    let command: TiptapFormattingCommand
}

import Foundation

/// Editor presentation and the current HTML draft; no credentials enter WebKit.
struct TiptapEditorState: Decodable, Equatable {
    let focused: Bool
    let isEmpty: Bool?
    let active: [String]
    let canUndo: Bool
    let canRedo: Bool
    let documentID: UUID
    var html: String?

    func isEnabled(_ command: TiptapFormattingCommand) -> Bool {
        switch command {
        case .undo: canUndo
        case .redo: canRedo
        default: true
        }
    }
}

enum TiptapFormattingCommand: String, CaseIterable {
    case bold
    case italic
    case underline
    case heading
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

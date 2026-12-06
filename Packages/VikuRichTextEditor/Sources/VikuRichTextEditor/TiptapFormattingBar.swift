import SwiftUI
import VikuDesignSystem

/// SwiftUI controls float above the keyboard using the host's keyboard safe area.
struct TiptapFormattingBar: View {
    let state: TiptapEditorState
    let onCommand: (TiptapFormattingCommand) -> Void
    @Environment(\.vikuPalette) private var palette

    var body: some View {
        Group {
            if #available(iOS 26, macOS 26, *) {
                controls.glassEffect(.regular, in: .capsule)
            } else {
                controls.background(.regularMaterial, in: .capsule)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Formatting", bundle: .module))
    }

    private var controls: some View {
        HStack(spacing: VikuSpacing.xs) {
            ScrollView(.horizontal) {
                HStack(spacing: VikuSpacing.xs) {
                    ForEach(TiptapFormattingCommand.allCases.filter { $0 != .dismissKeyboard }, id: \.self) { command in
                        commandButton(command)
                    }
                }
            }
            .scrollIndicators(.hidden)
            #if os(iOS)
            commandButton(.dismissKeyboard)
            #endif
        }
        .font(VikuFont.body)
        .padding(VikuSpacing.xs)
    }

    private func commandButton(_ command: TiptapFormattingCommand) -> some View {
        let active = state.active.contains(command.rawValue)
        return Button {
            onCommand(command)
        } label: {
            Image(systemName: command.symbol)
                .frame(minWidth: VikuSpacing.xxl, minHeight: VikuSpacing.xxl)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? palette.brand : palette.textPrimary)
        .disabled(!state.isEnabled(command))
        .accessibilityLabel(Text(verbatim: command.title))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private extension TiptapFormattingCommand {
    var title: String {
        switch self {
        case .bold: String(localized: "Bold", bundle: .module)
        case .italic: String(localized: "Italic", bundle: .module)
        case .underline: String(localized: "Underline", bundle: .module)
        case .heading: String(localized: "Heading", bundle: .module)
        case .bulletList: String(localized: "Bullets", bundle: .module)
        case .orderedList: String(localized: "Numbered", bundle: .module)
        case .taskList: String(localized: "Checklist", bundle: .module)
        case .codeBlock: String(localized: "Code", bundle: .module)
        case .table: String(localized: "Table", bundle: .module)
        case .undo: String(localized: "Undo", bundle: .module)
        case .redo: String(localized: "Redo", bundle: .module)
        case .dismissKeyboard: String(localized: "Hide Keyboard", bundle: .module)
        }
    }

    var symbol: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .heading: "textformat.size"
        case .bulletList: "list.bullet"
        case .orderedList: "list.number"
        case .taskList: "checklist"
        case .codeBlock: "chevron.left.forwardslash.chevron.right"
        case .table: "tablecells"
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .dismissKeyboard: "keyboard.chevron.compact.down"
        }
    }
}

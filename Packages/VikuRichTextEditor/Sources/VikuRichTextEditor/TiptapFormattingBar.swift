import SwiftUI
import VikuDesignSystem

/// SwiftUI controls float above the keyboard using the host's keyboard safe area.
struct TiptapFormattingBar: View {
    let state: TiptapEditorState
    let imageMenu: AnyView?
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
                    commandButton(.bold)
                    commandButton(.italic)
                    commandButton(.underline)
                    blockStyleMenu
                    commandButton(.bulletList)
                    commandButton(.orderedList)
                    commandButton(.taskList)
                    commandButton(.codeBlock)
                    commandButton(.table)
                    commandButton(.undo)
                    commandButton(.redo)
                }
            }
            .scrollIndicators(.hidden)
            if let imageMenu {
                Menu {
                    imageMenu
                } label: {
                    toolbarIcon("photo.badge.plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.textPrimary)
                .accessibilityLabel(Text("Insert Image", bundle: .module))
                .accessibilityIdentifier("descriptionEditor.insertImage")
            }
            #if os(iOS)
            commandButton(.dismissKeyboard)
            #endif
        }
        .font(VikuFont.body)
        .padding(VikuSpacing.xs)
    }

    private var blockStyleMenu: some View {
        Menu {
            Picker(selection: Binding(
                get: { state.blockStyle },
                set: {
                    if let style = $0 {
                        onCommand(.blockStyle(style))
                    }
                },
            )) {
                ForEach(TiptapBlockStyle.menuStyles, id: \.self) { style in
                    Label {
                        style.title
                    } icon: {
                        style.menuIcon
                    }
                    .tag(Optional(style))
                }
            } label: {
                Text("Heading", bundle: .module)
            }
            .pickerStyle(.inline)
        } label: {
            toolbarIcon("textformat.size")
        }
        .buttonStyle(.plain)
        .foregroundStyle(state.blockStyle?.isHeading == true ? palette.brand : palette.textPrimary)
        .accessibilityLabel(Text("Heading", bundle: .module))
        .accessibilityValue(state.blockStyle?.title ?? Text(verbatim: ""))
    }

    private func commandButton(_ button: TiptapFormattingButton) -> some View {
        let active = state.active.contains(button.rawValue)
        return Button {
            onCommand(.button(button))
        } label: {
            toolbarIcon(button.symbol)
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? palette.brand : palette.textPrimary)
        .disabled(!state.isEnabled(button))
        .accessibilityLabel(Text(verbatim: button.title))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func toolbarIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .frame(minWidth: VikuSpacing.xxl, minHeight: VikuSpacing.xxl)
            .contentShape(.rect)
    }
}

private extension TiptapBlockStyle {
    static let menuStyles: [Self] = [.paragraph, .heading1, .heading2, .heading3, .heading4]

    var isHeading: Bool {
        self != .paragraph
    }

    var title: Text {
        switch self {
        case .paragraph: Text("Paragraph", bundle: .module)
        default: Text("Heading \(rawValue)", bundle: .module)
        }
    }

    @MainActor
    var menuIcon: Image {
        Self.headingIcons[self] ?? Image(systemName: "paragraphsign")
    }

    /// Native menus require an image for each option. SF Symbols has no H1–H4 glyphs.
    @MainActor
    private static let headingIcons: [Self: Image] = Dictionary(
        uniqueKeysWithValues: menuStyles.filter(\.isHeading).map { style in
            let renderer = ImageRenderer(content: Text(verbatim: "H\(style.rawValue)")
                .font(VikuFont.caption.weight(.semibold))
                .foregroundStyle(.black))
            renderer.scale = 3
            #if os(iOS)
            let image = renderer.uiImage.map { Image(uiImage: $0.withRenderingMode(.alwaysTemplate)) }
            #else
            let image = renderer.nsImage.map {
                $0.isTemplate = true
                return Image(nsImage: $0)
            }
            #endif
            return (style, image ?? Image(systemName: "\(style.rawValue).square"))
        },
    )
}

private extension TiptapFormattingButton {
    var title: String {
        switch self {
        case .bold: String(localized: "Bold", bundle: .module)
        case .italic: String(localized: "Italic", bundle: .module)
        case .underline: String(localized: "Underline", bundle: .module)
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

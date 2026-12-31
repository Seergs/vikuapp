import SwiftUI
import VikuDesignSystem
import VikunjaCore

struct TiptapFormattingBar: View {
    let state: TiptapEditorState
    let imageMenu: AnyView?
    let hapticPresenter: HapticFeedbackPresenting
    let onCommand: @MainActor (TiptapFormattingCommand) -> Void
    @Environment(\.vikuPalette) private var palette

    var body: some View {
        Group {
            if state.toolbarMode == .format {
                formatPanel
                    .background(palette.cardBackground, in: .rect(cornerRadius: VikuRadius.md))
                    .overlay {
                        RoundedRectangle(cornerRadius: VikuRadius.md)
                            .strokeBorder(panelControlBackground)
                            .allowsHitTesting(false)
                    }
            } else if #available(iOS 26, macOS 26, *) {
                toolbar.glassEffect(.regular, in: .capsule)
            } else {
                toolbar.background(.regularMaterial, in: .capsule)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Formatting", bundle: .module))
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            switch state.toolbarMode {
            case .base:
                formatButton
                separator
                commandButton(.taskList)
                listsMenu
                linkButton
                insertMenu
                Spacer(minLength: 0)
            case .list:
                formatButton
                separator
                ViewThatFits(in: .horizontal) {
                    listActions
                    ScrollView(.horizontal) {
                        listActions
                    }
                    .scrollIndicators(.hidden)
                }
                Spacer(minLength: 0)
            case .codeBlock:
                formatButton
                separator
                TiptapCodeLanguageMenu(language: state.codeBlock?.language) {
                    onCommand(.codeLanguage($0))
                }
                insertMenu
                Spacer(minLength: 0)
            case .text:
                ViewThatFits(in: .horizontal) {
                    textActions
                    ScrollView(.horizontal) {
                        textActions
                    }
                    .scrollIndicators(.hidden)
                }
                Spacer(minLength: 0)
                separator
                formatButton
            case .table:
                ViewThatFits(in: .horizontal) {
                    tableActions
                    ScrollView(.horizontal) {
                        tableActions
                    }
                    .scrollIndicators(.hidden)
                }
                Spacer(minLength: 0)
            case .format:
                EmptyView()
            }
            keyboardButton
        }
        .padding(.horizontal, VikuSpacing.xs)
    }

    private var textActions: some View {
        HStack(spacing: 0) {
            commandButton(.bold)
            commandButton(.italic)
            commandButton(.strike)
            commandButton(.code)
            linkButton
        }
    }

    /// Indentation takes the link button's place, so the link moves to the insert menu.
    private var listActions: some View {
        HStack(spacing: 0) {
            commandButton(.taskList)
            listsMenu
            commandButton(.outdent)
            commandButton(.indent)
            insertMenu
        }
    }

    private var tableActions: some View {
        HStack(spacing: 0) {
            Label {
                Text("Table", bundle: .module)
            } icon: {
                Image(systemName: TiptapFormattingButton.table.symbol)
                    .font(VikuFont.body.weight(.semibold))
            }
            .font(VikuFont.footnote.weight(.semibold))
            .foregroundStyle(palette.brand)
            .padding(.horizontal, VikuSpacing.sm)
            .frame(minHeight: VikuSpacing.xxl - VikuSpacing.sm)
            .background(palette.brand.opacity(0.15), in: .capsule)
            .padding(.horizontal, VikuSpacing.xs)
            .accessibilityAddTraits(.isSelected)
            separator
            tableAction(.addRowAfter, label: Text("Row", bundle: .module))
            tableAction(.addColumnAfter, label: Text("Column", bundle: .module))
            tableMenu
        }
    }

    private func tableAction(_ command: TiptapFormattingButton, label: Text) -> some View {
        let enabled = state.availableCommands.contains(command)
        return Button {
            onCommand(.button(command))
        } label: {
            HStack(spacing: VikuSpacing.xs) {
                Image(systemName: command.symbol)
                    .font(VikuFont.title3)
                label.font(VikuFont.caption)
            }
            .padding(.horizontal, VikuSpacing.xs)
            .frame(minWidth: VikuSpacing.xxl, minHeight: VikuSpacing.xxl)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.textPrimary)
        .opacity(enabled ? 1 : 0.45)
        .disabled(!enabled)
        .accessibilityLabel(command.title)
    }

    private var formatPanel: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.xs) {
            HStack {
                Text("Formatting", bundle: .module)
                    .font(VikuFont.headline)
                    .foregroundStyle(palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.leading, VikuSpacing.sm)
                Spacer()
                iconButton("xmark", title: Text("Close Formatting", bundle: .module)) {
                    onCommand(.closeFormatPanel)
                }
            }

            ViewThatFits(in: .vertical) {
                formatControls
                ScrollView {
                    formatControls
                }
            }
        }
        .padding(VikuSpacing.sm)
    }

    private var formatControls: some View {
        let previews = TiptapBlockStyle.previews.map { style in
            TiptapBlockStylePreview(
                style: style, selected: state.blockStyle == style,
                enabled: state.availableBlockStyles.contains(style),
            ) {
                performPanelAction(.blockStyle(style))
            }
        }
        return VStack(alignment: .leading, spacing: VikuSpacing.sm) {
            ScrollView(.horizontal) {
                HStack(spacing: VikuSpacing.sm) {
                    ForEach(previews.indices, id: \.self) { @Sendable index in
                        previews[index]
                    }
                }
                .padding(.horizontal, VikuSpacing.sm)
            }
            .scrollIndicators(.hidden)

            HStack(spacing: VikuSpacing.sm) {
                panelGroup([.bold, .italic, .underline, .strike])
                panelGroup([.code])
                    .frame(width: VikuSpacing.xxl + VikuSpacing.md)
            }

            HStack(spacing: VikuSpacing.sm) {
                panelGroup([.bulletList, .orderedList, .taskList])
                panelGroup([.outdent, .indent])
            }

            panelGroup([.blockquote, .codeBlock], showsLabels: true)
        }
    }

    private func panelGroup(_ commands: [TiptapFormattingButton], showsLabels: Bool = false) -> some View {
        // SwiftUI can request ForEach children off the main actor during layout.
        let buttons = commands.map { command in
            TiptapPanelButton(
                command: command,
                showsLabel: showsLabels,
                active: state.active.contains(command),
                enabled: state.availableCommands.contains(command),
            ) {
                performPanelAction(.button(command))
            }
        }
        return HStack(spacing: 0) {
            ForEach(buttons.indices, id: \.self) { @Sendable index in
                if index > 0 {
                    Divider()
                        .frame(height: VikuSpacing.xl)
                        .accessibilityHidden(true)
                }
                buttons[index]
            }
        }
        .background(panelControlBackground)
        .clipShape(.rect(cornerRadius: VikuRadius.sm))
    }

    func performPanelAction(_ command: TiptapFormattingCommand) {
        hapticPresenter.play(.selection)
        onCommand(command)
    }

    private var panelControlBackground: Color {
        palette.textPrimary.opacity(0.07)
    }

    private var separator: some View {
        Divider()
            .frame(height: VikuSpacing.md)
            .accessibilityHidden(true)
    }

    private var formatButton: some View {
        Button {
            onCommand(.openFormatPanel)
        } label: {
            Text(verbatim: "Aa")
                .font(VikuFont.title3.weight(.semibold))
                .frame(width: VikuSpacing.xxl, height: VikuSpacing.xxl)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.textPrimary)
        .accessibilityLabel(Text("Formatting", bundle: .module))
        .accessibilityIdentifier("descriptionEditor.openFormatting")
    }

    private var linkTitle: Text {
        if state.editingLink {
            Text("Edit Link", bundle: .module)
        } else {
            Text("Insert Link", bundle: .module)
        }
    }

    private var linkButton: some View {
        iconButton("link", title: linkTitle, active: state.editingLink, enabled: state.canLink) {
            onCommand(.beginLink)
        }
        .accessibilityIdentifier("descriptionEditor.link")
    }

    @ViewBuilder
    private var keyboardButton: some View {
        #if os(iOS)
        separator
        commandButton(.dismissKeyboard)
        #endif
    }

    private var listsMenu: some View {
        let active = state.active.contains(.bulletList) || state.active.contains(.orderedList)
        let enabled = state.canUseLists
        return Menu {
            menuCommand(.bulletList)
            menuCommand(.orderedList)
        } label: {
            toolbarIcon("list.bullet", active: active)
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? palette.brand : palette.textPrimary)
        .opacity(enabled ? 1 : 0.45)
        .disabled(!enabled)
        .accessibilityLabel(Text("Lists", bundle: .module))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var insertMenu: some View {
        Menu {
            if state.toolbarMode == .list {
                Button {
                    onCommand(.beginLink)
                } label: {
                    Label {
                        linkTitle
                    } icon: {
                        Image(systemName: "link")
                    }
                }
                .disabled(!state.canLink)
                .accessibilityIdentifier("descriptionEditor.link")
            }
            menuCommand(.table)
            if let imageMenu {
                Menu {
                    imageMenu
                } label: {
                    Label {
                        Text("Photo or Image", bundle: .module)
                    } icon: {
                        Image(systemName: "photo.badge.plus")
                    }
                }
                .accessibilityIdentifier("descriptionEditor.insertImage")
            }
            menuCommand(.codeBlock)
            menuCommand(.blockquote)
            menuCommand(.horizontalRule)
        } label: {
            toolbarIcon("plus.circle")
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .foregroundStyle(palette.textPrimary)
        .accessibilityLabel(Text("Insert", bundle: .module))
        .accessibilityIdentifier("descriptionEditor.insert")
    }

    private var tableMenu: some View {
        Menu {
            Section {
                Toggle(isOn: Binding(
                    get: { state.hasHeaderRow },
                    set: { isOn in
                        if isOn != state.hasHeaderRow {
                            onCommand(.button(.toggleHeaderRow))
                        }
                    },
                )) {
                    Text("First Row as Header", bundle: .module)
                }
                .disabled(!state.availableCommands.contains(.toggleHeaderRow))
            }
            Section {
                menuCommand(.addRowBefore)
                menuCommand(.addColumnBefore)
            }
            Section {
                menuCommand(.moveRowUp)
                menuCommand(.moveRowDown)
                menuCommand(.moveColumnLeft)
                menuCommand(.moveColumnRight)
            }
            Section {
                menuCommand(.deleteRow)
                menuCommand(.deleteColumn)
                menuCommand(.deleteTable, role: .destructive)
            }
        } label: {
            toolbarIcon("ellipsis")
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .foregroundStyle(palette.textPrimary)
        .accessibilityLabel(Text("Table Options", bundle: .module))
    }

    private func menuCommand(_ button: TiptapFormattingButton, role: ButtonRole? = nil) -> some View {
        Button(role: role) {
            onCommand(.button(button))
        } label: {
            Label {
                button.title
            } icon: {
                Image(systemName: state.active.contains(button) ? "checkmark" : button.symbol)
            }
        }
        .disabled(!state.availableCommands.contains(button))
    }

    private func commandButton(_ button: TiptapFormattingButton) -> some View {
        iconButton(
            button.symbol, title: button.title, active: state.active.contains(button),
            enabled: button == .dismissKeyboard || state.availableCommands.contains(button),
        ) {
            onCommand(.button(button))
        }
    }

    private func iconButton(
        _ symbol: String,
        title: Text,
        active: Bool = false,
        enabled: Bool = true,
        action: @escaping @MainActor () -> Void,
    ) -> some View {
        Button(action: action) {
            toolbarIcon(symbol, active: active)
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? palette.brand : palette.textPrimary)
        .opacity(enabled ? 1 : 0.45)
        .disabled(!enabled)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func toolbarIcon(_ symbol: String, active: Bool = false) -> some View {
        Image(systemName: symbol)
            .font(VikuFont.title3)
            .frame(width: VikuSpacing.xxl, height: VikuSpacing.xxl)
            .background {
                if active {
                    Circle()
                        .fill(palette.brand.opacity(0.15))
                        .padding(VikuSpacing.xs)
                }
            }
            .contentShape(.rect)
    }
}

private struct TiptapCodeLanguageMenu: View {
    let language: String?
    let onSelect: @MainActor (String?) -> Void
    @Environment(\.vikuPalette) private var palette

    /// A language the editor doesn't offer, kept from another client.
    private var unlistedLanguage: String? {
        guard let language, TiptapCodeLanguage(rawValue: language) == nil else { return nil }
        return language
    }

    private var title: Text {
        guard let language else { return Text("Plain Text", bundle: .module) }
        return Text(verbatim: TiptapCodeLanguage(rawValue: language)?.name ?? language)
    }

    var body: some View {
        Menu {
            Picker(selection: Binding(
                get: { language },
                set: { selected in
                    if selected != language {
                        onSelect(selected)
                    }
                },
            )) {
                Text("Plain Text", bundle: .module).tag(String?.none)
                if let unlistedLanguage {
                    Text(verbatim: unlistedLanguage).tag(String?.some(unlistedLanguage))
                }
                ForEach(TiptapCodeLanguage.allCases, id: \.self) { @Sendable language in
                    Text(verbatim: language.name).tag(String?.some(language.rawValue))
                }
            } label: {
                Text("Code Language", bundle: .module)
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: VikuSpacing.xs) {
                title
                    .font(VikuFont.footnote.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(VikuFont.caption)
            }
            .padding(.horizontal, VikuSpacing.sm)
            .frame(minHeight: VikuSpacing.xxl - VikuSpacing.sm)
            .background(palette.brand.opacity(0.15), in: .capsule)
            .padding(.horizontal, VikuSpacing.xs)
            .frame(minHeight: VikuSpacing.xxl)
            .contentShape(.rect)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .foregroundStyle(palette.brand)
        .accessibilityLabel(Text("Code Language", bundle: .module))
        .accessibilityValue(title)
        .accessibilityIdentifier("descriptionEditor.codeLanguage")
    }
}

private struct TiptapPanelButton: View, Sendable {
    let command: TiptapFormattingButton
    let showsLabel: Bool
    let active: Bool
    let enabled: Bool
    let action: @MainActor () -> Void
    @Environment(\.vikuPalette) private var palette

    var body: some View {
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                if showsLabel {
                    HStack(spacing: VikuSpacing.sm) {
                        Image(systemName: command.symbol)
                        command.title.font(VikuFont.callout)
                    }
                    .padding(.horizontal, VikuSpacing.sm)
                }
                Image(systemName: command.symbol)
            }
            .font(VikuFont.title3)
            .frame(maxWidth: .infinity, minHeight: VikuSpacing.xxl)
            .contentShape(.rect)
            .foregroundStyle(active ? palette.brand : palette.textPrimary)
            .opacity(enabled ? 1 : 0.45)
            .background(active ? palette.brand.opacity(0.15) : .clear)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(command.title)
        .accessibilityIdentifier("descriptionEditor.formatCommand.\(command.rawValue)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct TiptapBlockStylePreview: View, Sendable {
    let style: TiptapBlockStyle
    let selected: Bool
    let enabled: Bool
    let action: @MainActor () -> Void
    @Environment(\.vikuPalette) private var palette

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: VikuRadius.sm)
        // The current style is usually unavailable as a conversion target (a
        // paragraph can't become a paragraph), but it must still read as the
        // selection rather than as a dimmed, disabled option.
        let dimmed = !enabled && !selected
        Button {
            if !selected {
                action()
            }
        } label: {
            style.preview
                .font(style.previewFont)
                .padding(.horizontal, VikuSpacing.md)
                .frame(minHeight: VikuSpacing.xxl)
                .foregroundStyle(selected ? palette.brand : palette.textPrimary)
                .background(palette.textPrimary.opacity(0.07), in: shape)
                .overlay {
                    if selected {
                        shape.strokeBorder(palette.brand, lineWidth: 2)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .opacity(dimmed ? 0.45 : 1)
        .disabled(dimmed)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private extension TiptapBlockStyle {
    static let previews: [Self] = [.heading1, .heading2, .heading3, .paragraph, .heading4]

    var preview: Text {
        switch self {
        case .paragraph: Text("Body", bundle: .module)
        case .heading1: Text("Title", bundle: .module)
        case .heading2: Text("Heading", bundle: .module)
        case .heading3: Text("Subheading", bundle: .module)
        case .heading4: Text("Small Heading", bundle: .module)
        default: Text("Heading \(rawValue)", bundle: .module)
        }
    }

    var previewFont: Font {
        switch self {
        case .heading1: VikuFont.title.bold()
        case .heading2: VikuFont.title2.bold()
        case .heading3: VikuFont.headline
        case .paragraph: VikuFont.body
        default: VikuFont.body.bold()
        }
    }
}

private extension TiptapFormattingButton {
    var title: Text {
        switch self {
        case .bold: Text("Bold", bundle: .module)
        case .italic: Text("Italic", bundle: .module)
        case .underline: Text("Underline", bundle: .module)
        case .strike: Text("Strikethrough", bundle: .module)
        case .code: Text("Inline Code", bundle: .module)
        case .bulletList: Text("Bullets", bundle: .module)
        case .orderedList: Text("Numbered", bundle: .module)
        case .taskList: Text("Checklist", bundle: .module)
        case .indent: Text("Increase List Indent", bundle: .module)
        case .outdent: Text("Decrease List Indent", bundle: .module)
        case .blockquote: Text("Quote", bundle: .module)
        case .codeBlock: Text("Code Block", bundle: .module)
        case .horizontalRule: Text("Divider Line", bundle: .module)
        case .table: Text("Table", bundle: .module)
        case .addRowAfter: Text("Add Row Below", bundle: .module)
        case .addColumnAfter: Text("Add Column to the Right", bundle: .module)
        case .addRowBefore: Text("Add Row Above", bundle: .module)
        case .addColumnBefore: Text("Add Column to the Left", bundle: .module)
        case .toggleHeaderRow: Text("First Row as Header", bundle: .module)
        case .moveRowUp: Text("Move Row Up", bundle: .module)
        case .moveRowDown: Text("Move Row Down", bundle: .module)
        case .moveColumnLeft: Text("Move Column Left", bundle: .module)
        case .moveColumnRight: Text("Move Column Right", bundle: .module)
        case .deleteRow: Text("Delete Row", bundle: .module)
        case .deleteColumn: Text("Delete Column", bundle: .module)
        case .deleteTable: Text("Delete Table", bundle: .module)
        case .dismissKeyboard: Text("Hide Keyboard", bundle: .module)
        }
    }

    var symbol: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .strike: "strikethrough"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .bulletList: "list.bullet"
        case .orderedList: "list.number"
        case .taskList: "checklist"
        case .indent: "increase.indent"
        case .outdent: "decrease.indent"
        case .blockquote: "quote.opening"
        case .codeBlock: "curlybraces"
        case .horizontalRule: "minus"
        case .table: "tablecells"
        case .addRowAfter: "rectangle.bottomthird.inset.filled"
        case .addColumnAfter: "rectangle.trailingthird.inset.filled"
        case .addRowBefore: "rectangle.topthird.inset.filled"
        case .addColumnBefore: "rectangle.leadingthird.inset.filled"
        case .toggleHeaderRow: "tablecells"
        case .moveRowUp: "arrow.up"
        case .moveRowDown: "arrow.down"
        case .moveColumnLeft: "arrow.left"
        case .moveColumnRight: "arrow.right"
        case .deleteRow, .deleteColumn: "minus"
        case .deleteTable: "trash"
        case .dismissKeyboard: "keyboard.chevron.compact.down"
        }
    }
}

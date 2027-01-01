import SwiftUI

/// Renders a Vikunja rich-text field (a task description or comment body) as
/// native SwiftUI.
///
/// Vikunja stores these as HTML from its web editor; `RichText.parse(_:)` does
/// the HTML work and this view walks the resulting blocks. Text color is
/// inherited from the caller's `.foregroundStyle`; `baseFont` sets the
/// paragraph/list size and headings scale up from there.
///
/// The covered subset (paragraphs, headings, bold/italic/strikethrough/
/// underline/highlight/code, links, lists, task lists, blockquotes, code blocks, rules,
/// images, tables) matches what the editor emits. Images load through the
/// loader set with `.richTextImageLoader(_:)`.
public struct RichTextView: View {
    private let blocks: [RichTextBlock]
    private let baseFont: Font
    private let taskLinks: [String: RichTextTaskLink]
    private let onTaskToggle: ((Int) -> Void)?
    private let onTextTap: (() -> Void)?
    private let taskTogglingEnabled: Bool

    public init(
        html: String, baseFont: Font = VikuFont.callout,
        taskTogglingEnabled: Bool = true,
        onTaskToggle: ((Int) -> Void)? = nil,
        onTextTap: (() -> Void)? = nil,
    ) {
        self.init(
            blocks: RichText.parse(html), baseFont: baseFont,
            taskTogglingEnabled: taskTogglingEnabled,
            onTaskToggle: onTaskToggle, onTextTap: onTextTap,
        )
    }

    /// - Parameter taskLinks: the tasks to show in place of their URLs, by
    ///   link target. Links without an entry show as they are.
    public init(
        blocks: [RichTextBlock], baseFont: Font = VikuFont.callout,
        taskLinks: [String: RichTextTaskLink] = [:],
        taskTogglingEnabled: Bool = true,
        onTaskToggle: ((Int) -> Void)? = nil,
        onTextTap: (() -> Void)? = nil,
    ) {
        self.blocks = blocks
        self.baseFont = baseFont
        self.taskLinks = taskLinks
        self.onTaskToggle = onTaskToggle
        self.onTextTap = onTextTap
        self.taskTogglingEnabled = taskTogglingEnabled
    }

    /// Whether this content includes text to tap. Without any, such as an
    /// image or a task link that opens on its own, callers need another way to
    /// edit.
    public var hasTextTapTarget: Bool {
        blocks.contains { $0.hasTextTapTarget(taskLinks: taskLinks) }
    }

    public var body: some View {
        RichTextBlocksView(blocks: blocks, baseFont: baseFont)
            .environment(\.richTextTaskLinks, taskLinks)
            .environment(\.richTextTaskToggle, onTaskToggle)
            .environment(\.richTextTaskTogglingEnabled, taskTogglingEnabled)
            .modifier(RichTextEditGesture(onTextTap: onTextTap))
    }
}

private extension RichTextBlock {
    func hasTextTapTarget(taskLinks: [String: RichTextTaskLink]) -> Bool {
        switch self {
        case let .paragraph(runs):
            runs.loneTaskLink(in: taskLinks) == nil
        case .heading, .codeBlock:
            true
        case let .bulletList(items), let .orderedList(_, items):
            items.contains { $0.content.contains { $0.hasTextTapTarget(taskLinks: taskLinks) } }
        case let .taskList(items):
            items.contains { $0.content.contains { $0.hasTextTapTarget(taskLinks: taskLinks) } }
        case let .blockquote(blocks):
            blocks.contains { $0.hasTextTapTarget(taskLinks: taskLinks) }
        case let .table(table):
            table.rows.joined().contains { $0.content.contains { $0.hasTextTapTarget(taskLinks: taskLinks) } }
        case .thematicBreak, .image:
            false
        }
    }
}

private extension EnvironmentValues {
    @Entry var richTextTaskLinks: [String: RichTextTaskLink] = [:]
    @Entry var richTextTaskToggle: ((Int) -> Void)?
    @Entry var richTextTaskTogglingEnabled = true
    /// How many bullet lists enclose the current content, so nested bullets
    /// can alternate between filled and outlined.
    @Entry var richTextBulletDepth = 0
}

/// Covers the whole content, not each block, so the space beside a narrow
/// table, its cell padding, list markers and block gaps respond like text does.
/// Links, checkboxes and image buttons inside keep their own action.
private struct RichTextEditGesture: ViewModifier {
    let onTextTap: (() -> Void)?

    func body(content: Content) -> some View {
        if let onTextTap {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: onTextTap)
        } else {
            content
        }
    }
}

/// A run of block-level nodes, stacked vertically. Reused for the top level and
/// for the contents of a blockquote or list item.
struct RichTextBlocksView: View {
    let blocks: [RichTextBlock]
    let baseFont: Font

    var body: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.sm) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                RichTextBlockView(block: block, baseFont: baseFont)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RichTextBlockView: View {
    let block: RichTextBlock
    let baseFont: Font

    @Environment(\.vikuPalette) private var palette
    @Environment(\.richTextTaskLinks) private var taskLinks

    var body: some View {
        switch block {
        case let .paragraph(runs):
            if let link = runs.loneTaskLink(in: taskLinks) {
                RichTextTaskLinkPill(href: link.href, task: link.task, baseFont: baseFont)
            } else {
                paragraph(runs)
            }

        case let .heading(level, runs):
            Text(
                RichTextInline.attributedString(
                    runs,
                    baseFont: headingFont(level),
                    inlineCodeBackground: palette.fieldBackground,
                    strikethroughText: palette.textTertiary,
                    taskLinks: taskLinks,
                ),
            )
            .font(headingFont(level))
            .fontWeight(.semibold)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, VikuSpacing.xs)

        case let .bulletList(items):
            RichTextBulletListView(items: items.map(\.content), baseFont: baseFont)

        case let .orderedList(start, items):
            RichTextListView(
                markers: items.indices.map { "\(start + $0)." },
                items: items.map(\.content),
                baseFont: baseFont,
            )

        case let .taskList(items):
            RichTextTaskListView(items: items, baseFont: baseFont)

        case let .blockquote(inner):
            RichTextQuoteView(blocks: inner, baseFont: baseFont)

        case let .codeBlock(text, language):
            RichTextCodeBlockView(text: text, language: language)

        case .thematicBreak:
            Divider().padding(.vertical, VikuSpacing.xs)

        case let .image(image):
            RichTextImageView(image: image)

        case let .table(table):
            RichTextTableView(table: table, baseFont: baseFont)
        }
    }

    private func paragraph(_ runs: [RichTextRun]) -> some View {
        Text(
            RichTextInline.attributedString(
                runs,
                baseFont: baseFont,
                inlineCodeBackground: palette.fieldBackground,
                strikethroughText: palette.textTertiary,
                taskLinks: taskLinks,
            ),
        )
        .font(baseFont)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: VikuFont.title2
        case 2: VikuFont.title3
        case 3: VikuFont.headline
        default: VikuFont.subheadline
        }
    }
}

// MARK: - Lists

/// Bullets sit flush with the surrounding paragraphs, and alternate between
/// filled and outlined circles at each nesting level so nested lists stay
/// easy to tell apart.
private struct RichTextBulletListView: View {
    let items: [[RichTextBlock]]
    let baseFont: Font

    @Environment(\.vikuPalette) private var palette
    @Environment(\.richTextBulletDepth) private var depth

    /// The filled dot carries more visual weight than the ring, so it's drawn
    /// a little smaller to look the same size.
    private static let filledBulletScale = 0.5
    private static let outlinedBulletScale = 0.6

    private var isFilled: Bool {
        depth.isMultiple(of: 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.xs) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, content in
                HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.xs) {
                    // A text-embedded symbol lines up with the item's first
                    // line at any Dynamic Type size; the leading-anchored
                    // scale shrinks it in place without moving it off the margin.
                    Text(Image(systemName: isFilled ? "circle.fill" : "circle"))
                        .font(baseFont)
                        .imageScale(.small)
                        .fontWeight(.bold) // keeps the outlined ring visible once scaled down
                        .scaleEffect(isFilled ? Self.filledBulletScale : Self.outlinedBulletScale, anchor: .leading)
                        .foregroundStyle(palette.textTertiary)
                        .accessibilityHidden(true)
                    RichTextBlocksView(blocks: content, baseFont: baseFont)
                        .environment(\.richTextBulletDepth, depth + 1)
                }
            }
        }
    }
}

/// Numbered list, flush with the surrounding paragraphs.
private struct RichTextListView: View {
    let markers: [String]
    let items: [[RichTextBlock]]
    let baseFont: Font

    @Environment(\.vikuPalette) private var palette

    private var widestMarker: String {
        markers.max { $0.count < $1.count } ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.xs) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, content in
                HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.sm) {
                    // Every marker takes the widest one's width, right-aligned,
                    // so the widest starts at the paragraph margin and the
                    // periods (and item text) line up from "9." to "10.".
                    ZStack(alignment: .trailing) {
                        Text(verbatim: widestMarker).hidden()
                        Text(verbatim: markers[index])
                    }
                    .font(baseFont)
                    .monospacedDigit()
                    .foregroundStyle(palette.textTertiary)
                    RichTextBlocksView(blocks: content, baseFont: baseFont)
                }
            }
        }
    }
}

private struct RichTextTaskListView: View {
    @Environment(\.richTextTaskToggle) private var onTaskToggle
    @Environment(\.richTextTaskTogglingEnabled) private var taskTogglingEnabled

    let items: [RichTextTaskItem]
    let baseFont: Font

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.xs) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.sm) {
                    if let onTaskToggle, let index = item.sourceTokenIndex {
                        Button {
                            // Not `.disabled`: that dims every checkbox for the
                            // instant a toggle is saving, so the whole list flickers.
                            // Not `.allowsHitTesting(false)` either: the tap would
                            // fall through to the edit gesture behind it.
                            guard taskTogglingEnabled else { return }
                            onTaskToggle(index)
                        } label: {
                            checkbox(item)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: RichText.plainText(from: item.content)))
                        .accessibilityValue(
                            item.isChecked
                                ? String(localized: "Checked", bundle: .module)
                                : String(localized: "Unchecked", bundle: .module),
                        )
                        .accessibilityHint(
                            item.isChecked
                                ? String(localized: "Uncheck item", bundle: .module)
                                : String(localized: "Check item", bundle: .module),
                        )
                    } else {
                        checkbox(item)
                    }
                    RichTextBlocksView(blocks: item.content, baseFont: baseFont)
                        .strikethrough(item.isChecked)
                        .modifier(RichTextDoneStyle(isDone: item.isChecked))
                }
            }
        }
    }

    private func checkbox(_ item: RichTextTaskItem) -> some View {
        Image(systemName: item.isChecked ? "checkmark.circle.fill" : "circle")
            .font(baseFont)
            .foregroundStyle(item.isChecked ? palette.brand : palette.textTertiary)
    }
}

/// A completed checklist item takes the same dimmed color as struck-through
/// text in a paragraph. An open item keeps the color it inherits.
private struct RichTextDoneStyle: ViewModifier {
    let isDone: Bool

    @Environment(\.vikuPalette) private var palette

    func body(content: Content) -> some View {
        if isDone {
            content.foregroundStyle(palette.textTertiary)
        } else {
            content
        }
    }
}

// MARK: - Blockquote

private struct RichTextQuoteView: View {
    let blocks: [RichTextBlock]
    let baseFont: Font

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        HStack(spacing: VikuSpacing.sm) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(palette.textTertiary)
                .frame(width: 3)
            RichTextBlocksView(blocks: blocks, baseFont: baseFont)
                .foregroundStyle(palette.textTertiary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Table

/// A bordered grid that scrolls sideways when it's wider than the screen,
/// like a code block. Header cells (`<th>`) get a tinted background and
/// semibold text; every column sizes to its widest cell, up to a cap so one
/// long cell wraps instead of pushing the rest off screen.
private struct RichTextTableView: View {
    let table: RichTextTable
    let baseFont: Font

    @Environment(\.vikuPalette) private var palette
    @ScaledMetric(relativeTo: .callout) private var maxColumnWidth: CGFloat = 240

    private var columnCount: Int {
        table.rows.map(\.count).max() ?? 0
    }

    private var ruleColor: Color {
        palette.textTertiary.opacity(0.3)
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIndex, row in
                    if rowIndex > 0 {
                        ruleColor.frame(height: 1)
                    }
                    GridRow {
                        ForEach(0 ..< columnCount, id: \.self) { column in
                            cell(column < row.count ? row[column] : nil)
                                .overlay(alignment: .leading) {
                                    if column > 0 {
                                        ruleColor.frame(width: 1)
                                    }
                                }
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous)
                    .strokeBorder(ruleColor, lineWidth: 1)
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func cell(_ cell: RichTextTableCell?) -> some View {
        RichTextCellWidthCap(maxWidth: maxColumnWidth) {
            RichTextBlocksView(blocks: cell?.content ?? [], baseFont: baseFont)
                .fontWeight(cell?.isHeader == true ? .semibold : nil)
        }
        .padding(.horizontal, VikuSpacing.sm)
        .padding(.vertical, VikuSpacing.xs)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(cell?.isHeader == true ? palette.fieldBackground : Color.clear)
    }
}

/// Sizes a cell to its natural width, capped at `maxWidth`, and measures its
/// height at that width. `.frame(maxWidth:)` alone isn't enough inside a
/// horizontal scroll view: it measures wrapped text at its unwrapped width,
/// so the row comes out too short and the second line is clipped.
private struct RichTextCellWidthCap: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let width = cappedWidth(content, proposal: proposal)
        return CGSize(width: width, height: content.sizeThatFits(.init(width: width, height: nil)).height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(
            at: bounds.origin,
            proposal: .init(width: bounds.width, height: bounds.height),
        )
    }

    private func cappedWidth(_ content: LayoutSubview, proposal: ProposedViewSize) -> CGFloat {
        let natural = content.sizeThatFits(.unspecified).width
        return min(natural, maxWidth, proposal.width ?? .infinity)
    }
}

// MARK: - Inline runs

enum RichTextInline {
    /// Builds one `AttributedString` from a paragraph's runs, applying each
    /// run's styling and link. `baseFont` is only needed for the inline-code
    /// runs, which switch to a monospaced face of the same size. Struck-through
    /// runs switch to `strikethroughText`, a dimmer color, so crossed-out text
    /// reads as done, like a completed checklist item.
    static func attributedString(
        _ runs: [RichTextRun],
        baseFont: Font,
        inlineCodeBackground: Color,
        strikethroughText: Color,
        taskLinks: [String: RichTextTaskLink] = [:],
    ) -> AttributedString {
        var result = AttributedString()
        for run in runs {
            if let href = run.link, let task = run.taskLink(in: taskLinks) {
                result.append(attributed(task, href: href, run: run, strikethroughText: strikethroughText))
                continue
            }
            result.append(attributed(
                run,
                baseFont: baseFont,
                inlineCodeBackground: inlineCodeBackground,
                strikethroughText: strikethroughText,
            ))
        }
        return result
    }

    /// A task link inside a sentence: its identifier and title in place of the
    /// URL. A capsule can't wrap with the text around it.
    private static func attributed(
        _ task: RichTextTaskLink,
        href: String,
        run: RichTextRun,
        strikethroughText: Color,
    ) -> AttributedString {
        var title = AttributedString(task.title)
        if task.isDone {
            title.strikethroughStyle = .single
        }
        var piece = AttributedString(task.identifier.map { $0 + "\u{00A0}" } ?? "")
        piece.append(title)
        if task.isDone {
            // Strikethrough alone isn't announced by VoiceOver.
            piece.append(AttributedString("\u{00A0}✓"))
            piece.foregroundColor = strikethroughText
        }
        if run.styles.contains(.bold) {
            piece.inlinePresentationIntent = .stronglyEmphasized
        }
        piece.link = URL(string: href.trimmingCharacters(in: .whitespacesAndNewlines))

        // The URL's run can carry the space that separates it from the text.
        var result = AttributedString(run.text.prefix(while: \.isWhitespace))
        result.append(piece)
        result.append(AttributedString(String(run.text.reversed().prefix(while: \.isWhitespace).reversed())))
        return result
    }

    private static func attributed(
        _ run: RichTextRun,
        baseFont: Font,
        inlineCodeBackground: Color,
        strikethroughText: Color,
    ) -> AttributedString {
        var piece = AttributedString(run.text)

        var intent: InlinePresentationIntent = []
        if run.styles.contains(.bold) {
            intent.insert(.stronglyEmphasized)
        }
        if run.styles.contains(.italic) {
            intent.insert(.emphasized)
        }
        if run.styles.contains(.strikethrough) {
            intent.insert(.strikethrough)
            piece.foregroundColor = strikethroughText
        }
        if !intent.isEmpty {
            piece.inlinePresentationIntent = intent
        }

        if run.styles.contains(.underline) {
            piece.underlineStyle = .single
        }

        if run.styles.contains(.highlight) {
            piece.backgroundColor = VikuColor.textHighlight
        }

        if run.styles.contains(.code) {
            piece.font = baseFont.monospaced()
            piece.backgroundColor = inlineCodeBackground
        }

        if let link = run.link, let url = URL(string: link.trimmingCharacters(in: .whitespaces)) {
            piece.link = url
            piece.underlineStyle = .single
        }

        return piece
    }
}

// MARK: - Preview

#if DEBUG
#Preview("Rich text") {
    ScrollView {
        RichTextView(html: """
        <h1>Release checklist</h1>
        <p>The <strong>big</strong> items before we <em>ship</em>, see the
        <a href="https://vikunja.io">docs</a>.</p>
        <ul>
          <li>Bump the version</li>
          <li>Update the changelog<ul><li>group by area</li></ul></li>
        </ul>
        <ul data-type="taskList">
          <li data-checked="true" data-type="taskItem"><div><p>Freeze the branch</p></div></li>
          <li data-checked="false" data-type="taskItem"><div><p>Tag the build</p></div></li>
        </ul>
        <blockquote><p>Remember to notify the community first.</p></blockquote>
        <pre><code class="language-swift">// Bump before tagging
        struct Release {
            let version = "1.2.0"
            func ship(after days: Int = 2) async throws {}
        }</code></pre>
        <pre><code>plain text, no language</code></pre>
        <hr>
        <p>Ping <code>@release-team</code> when done, it's <mark>blocking</mark>.</p>
        <table><tbody>
          <tr><th><p>Platform</p></th><th><p>Owner</p></th><th><p>Status</p></th></tr>
          <tr><td><p>iOS</p></td><td><p>Ana</p></td><td><p><mark>Ready</mark></p></td></tr>
          <tr><td><p>Web</p></td><td><p>Luis</p></td><td><p>Waiting on the API review</p></td></tr>
        </tbody></table>
        """)
        .foregroundStyle(VikuColor.textSecondary)
        .padding()
    }
}
#endif

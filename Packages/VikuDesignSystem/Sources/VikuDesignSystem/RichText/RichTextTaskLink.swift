import SwiftUI

/// What a link to another task shows in place of its URL.
public struct RichTextTaskLink: Equatable, Sendable {
    /// The task's short name, such as "VIKU-367", when known.
    public var identifier: String?
    public var title: String
    public var isDone: Bool

    public init(identifier: String?, title: String, isDone: Bool) {
        self.identifier = identifier
        self.title = title
        self.isDone = isDone
    }
}

public extension RichText {
    /// Every distinct link target in `blocks`, verbatim.
    static func linkTargets(in blocks: [RichTextBlock]) -> Set<String> {
        blocks.reduce(into: []) { $0.formUnion(linkTargets(in: $1)) }
    }

    private static func linkTargets(in block: RichTextBlock) -> Set<String> {
        switch block {
        case let .paragraph(runs), let .heading(_, runs):
            Set(runs.compactMap(\.link))
        case let .bulletList(items), let .orderedList(_, items):
            linkTargets(in: items.flatMap(\.content))
        case let .taskList(items):
            linkTargets(in: items.flatMap(\.content))
        case let .blockquote(blocks):
            linkTargets(in: blocks)
        case let .table(table):
            linkTargets(in: table.rows.joined().flatMap(\.content))
        case .codeBlock, .thematicBreak, .image:
            []
        }
    }
}

extension RichTextRun {
    /// The task this run stands for. Only a link that still shows its own URL
    /// becomes a task; text someone wrote for a link stays as written.
    func taskLink(in taskLinks: [String: RichTextTaskLink]) -> RichTextTaskLink? {
        guard let link, text.trimmed == link.trimmed else { return nil }
        return taskLinks[link]
    }
}

extension [RichTextRun] {
    /// The task link that makes up the whole paragraph, if that's all it holds.
    func loneTaskLink(in taskLinks: [String: RichTextTaskLink]) -> (href: String, task: RichTextTaskLink)? {
        guard !taskLinks.isEmpty else { return nil }
        let visible = filter { !$0.text.trimmed.isEmpty }
        guard visible.count == 1, let href = visible[0].link, let task = visible[0].taskLink(in: taskLinks)
        else { return nil }
        return (href, task)
    }
}

private extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A task link on its own line: a capsule with the task's identifier and title,
/// struck through once the task is done. Opens through `openURL`, like any
/// other link in the text.
struct RichTextTaskLinkPill: View {
    let href: String
    let task: RichTextTaskLink

    @Environment(\.openURL) private var openURL
    @Environment(\.vikuPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var shape: some InsettableShape {
        RoundedRectangle(cornerRadius: VikuRadius.lg, style: .continuous)
    }

    var body: some View {
        Button {
            if let url = URL(string: href.trimmed) {
                openURL(url)
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.xs + VikuSpacing.xxs) {
                if let identifier = task.identifier {
                    Text(verbatim: identifier)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                Text(verbatim: task.title)
                    .strikethrough(task.isDone)
                    .foregroundStyle(task.isDone ? palette.textSecondary : palette.textPrimary)
                    // One line barely fits a word at the largest text sizes.
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                    .multilineTextAlignment(.leading)
                if task.isDone {
                    Image(systemName: "checkmark")
                        .font(VikuFont.caption2.weight(.semibold))
                        .foregroundStyle(palette.textSecondary)
                }
            }
            // The border and padding already add weight, so the text stays
            // smaller than the paragraphs around it.
            .font(VikuFont.footnote)
            .padding(.horizontal, VikuSpacing.sm + VikuSpacing.xxs)
            .padding(.vertical, VikuSpacing.xs)
            .background(palette.fieldBackground, in: shape)
            .overlay { shape.strokeBorder(palette.textTertiary.opacity(0.4), lineWidth: 1) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [task.identifier, task.title].compactMap(\.self).joined(separator: ", ")))
        .accessibilityValue(task.isDone ? Text("Done", bundle: .module) : Text(verbatim: ""))
        .accessibilityHint(Text("Opens the task", bundle: .module))
        .accessibilityAddTraits(.isLink)
        .accessibilityRemoveTraits(.isButton)
    }
}

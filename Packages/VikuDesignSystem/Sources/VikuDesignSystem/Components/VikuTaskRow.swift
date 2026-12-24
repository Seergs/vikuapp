import SwiftUI
import VikunjaCore

/// The compact task row shared by Today, project lists, Search, and Kanban.
/// A circular completion checkbox, a
/// strikethrough-on-done title, a metadata row (project dot + name,
/// due date or an "Overdue" label, description checklist progress, relation
/// and pending-sync glyphs), up to two label pills plus a "+N" overflow pill,
/// and a trailing priority dot.
///
/// The whole row is tappable (`onOpen`); the checkbox handles its own tap so
/// it never bubbles up. Callers supply the long-press menu via
/// `contextMenu` — its contents differ per screen (Search has no "Move",
/// etc.).
public struct VikuTaskRow<Menu: View>: View {
    /// The number of label pills shown inline before collapsing the rest into
    /// a "+N" pill.
    public static var labelDisplayLimit: Int {
        2
    }

    private let task: VikunjaTask
    private let project: Project?
    private let showsProjectBadge: Bool
    private let showsDueTime: Bool
    private let inlineLabels: Bool
    private let allowsCompletionChanges: Bool
    private let isSelected: Bool?
    private let onToggle: () -> Void
    private let onOpen: () -> Void
    @ViewBuilder private let contextMenu: () -> Menu

    @Environment(\.vikuPalette) private var palette
    @Environment(\.vikuReferenceDate) private var referenceDate
    @Environment(\.calendar) private var calendar
    @Environment(\.visiblePendingSyncStatuses) private var pendingSyncStatuses

    private var syncStatus: SyncItemStatus? {
        pendingSyncStatuses[SyncItemKey(kind: .task, id: task.id)]
    }

    /// - Parameters:
    ///   - task: the task to render.
    ///   - project: the task's project. Drives the checkbox tint and, when
    ///     `showsProjectBadge` is `true`, the metadata row's dot + name.
    ///   - showsProjectBadge: whether to show the project dot + name in the
    ///     metadata row. A project's own overview passes `false` (the project
    ///     is already the screen title); everywhere else leaves it `true`.
    ///   - showsDueTime: include the time of day in the due date. Overdue tasks
    ///     then show when they were due, in the danger color, instead of the
    ///     "Overdue" label. Today passes `true`.
    ///   - inlineLabels: show label pills on the metadata row, to the right
    ///     of the due date, instead of their own wrapped row below. Kanban's
    ///     narrow card passes `true`; every full-width list row leaves it
    ///     `false`.
    ///   - isSelected: non-nil replaces completion with list selection and disables the context menu.
    ///   - onToggle: completion checkbox tapped.
    ///   - onOpen: the row (anywhere but the checkbox) tapped.
    ///   - contextMenu: the long-press menu contents for this screen.
    public init(
        task: VikunjaTask,
        project: Project?,
        showsProjectBadge: Bool = true,
        showsDueTime: Bool = false,
        inlineLabels: Bool = false,
        allowsCompletionChanges: Bool = true,
        isSelected: Bool? = nil,
        onToggle: @escaping () -> Void,
        onOpen: @escaping () -> Void,
        @ViewBuilder contextMenu: @escaping () -> Menu,
    ) {
        self.task = task
        self.project = project
        self.showsProjectBadge = showsProjectBadge
        self.showsDueTime = showsDueTime
        self.inlineLabels = inlineLabels
        self.allowsCompletionChanges = allowsCompletionChanges
        self.isSelected = isSelected
        self.onToggle = onToggle
        self.onOpen = onOpen
        self.contextMenu = contextMenu
    }

    private var checkboxColor: Color {
        project.flatMap { Color(vikuHex: $0.hexColor) } ?? palette.brand
    }

    private var now: Date {
        referenceDate ?? Date()
    }

    private var isOverdue: Bool {
        guard let dueDate = task.dueDate, !task.isDone else { return false }
        return dueDate < now
    }

    private var badge: (title: String, color: Color)? {
        guard showsProjectBadge, let project else { return nil }
        return (project.title, checkboxColor)
    }

    private var hasBaseMetadata: Bool {
        badge != nil || task.dueDate != nil || (inlineLabels && !task.labels.isEmpty)
    }

    private var accessibilityID: String {
        switch task.id {
        case let .remote(id): "task.remote.\(id)"
        case let .local(id): "task.local.\(id.uuidString)"
        }
    }

    /// The title, with the pending-sync glyph appended inline when there is no
    /// metadata row to put it in. Concatenating it into the same `Text`
    /// instead of adding a sibling view means it flows after the title's last
    /// line rather than reserving its own column and narrowing the title.
    private func titleText(hasMetadataLine: Bool) -> Text {
        let title = Text(task.title)
            .font(VikuFont.body)
            .fontWeight(.medium)
            .strikethrough(task.isDone)
            .foregroundStyle(task.isDone ? palette.textTertiary : Color.primary)

        guard let syncStatus, !hasMetadataLine else { return title }

        return title
            + Text(verbatim: " ")
            + Text(Image(systemName: syncStatus.pendingSyncSymbolName))
            .font(VikuFont.caption2)
            .foregroundColor(syncStatus.pendingSyncColor(in: palette))
    }

    public var body: some View {
        if let isSelected {
            Button(action: onOpen) {
                rowContent
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: task.title))
            .accessibilityValue(isSelected
                ? Text("Selected", bundle: .module)
                : Text("Not selected", bundle: .module))
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        } else if Menu.self == EmptyView.self {
            // The host may provide a menu around the whole painted card.
            // Do not install an empty nested interaction on its inner row.
            rowContent
                .onTapGesture(perform: onOpen)
        } else {
            rowContent
                .onTapGesture(perform: onOpen)
                .contextMenu(menuItems: contextMenu)
        }
    }

    private var rowContent: some View {
        let checklistProgress = RichText.checklistProgress(in: task.description)
        let hasMetadataLine = hasBaseMetadata || checklistProgress != nil

        return HStack(alignment: .top, spacing: VikuSpacing.sm + VikuSpacing.xxs) {
            if let isSelected {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(VikuFont.title2)
                    .foregroundStyle(isSelected ? palette.brand : palette.textSecondary)
                    .accessibilityHidden(true)
            } else {
                checkbox
                    .padding(.top, 1)
            }

            VStack(alignment: .leading, spacing: VikuSpacing.xs + VikuSpacing.xxs) {
                HStack(spacing: VikuSpacing.xs) {
                    titleText(hasMetadataLine: hasMetadataLine)
                        .accessibilityIdentifier("\(accessibilityID).title")

                    if !hasMetadataLine, task.hasRelations {
                        linkGlyph
                    }
                }

                if let checklistProgress {
                    // Keep the ring and count together when metadata fills the line.
                    ViewThatFits(in: .horizontal) {
                        metadataRow(checklistProgress: checklistProgress)

                        VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
                            if hasBaseMetadata || task.hasRelations || syncStatus != nil {
                                metadataRow()
                            }
                            TaskRowChecklistProgress(progress: checklistProgress)
                        }
                    }
                } else if hasMetadataLine {
                    metadataRow()
                }

                if !task.labels.isEmpty, !inlineLabels {
                    labelChips
                }
            }

            Spacer(minLength: VikuSpacing.sm)

            if let priorityColor = VikuColor.Priority.dot(for: task.priority) {
                Circle()
                    .fill(priorityColor)
                    .frame(width: 8, height: 8)
                    .padding(.top, VikuSpacing.xs)
            }
        }
        .contentShape(Rectangle())
    }

    private var checkbox: some View {
        Button(action: onToggle) {
            Circle()
                .strokeBorder(task.isDone ? Color.clear : checkboxColor, lineWidth: 2)
                .background(Circle().fill(task.isDone ? checkboxColor : Color.clear))
                .frame(width: 24, height: 24)
                .overlay {
                    if task.isDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(!allowsCompletionChanges)
        .accessibilityIdentifier("\(accessibilityID).completion")
    }

    private func metadataRow(checklistProgress: RichTextChecklistProgress? = nil) -> some View {
        HStack(spacing: VikuSpacing.xs + VikuSpacing.xxs) {
            if let badge {
                HStack(spacing: VikuSpacing.xs) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(badge.color)
                        .frame(width: 6, height: 6)
                    Text(badge.title)
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(palette.textSecondary)
                        .truncationMode(.tail)
                }
            }

            if badge != nil, isOverdue || task.dueDate != nil {
                Text(verbatim: "·")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
            }

            // The due date / "Overdue" label and the relations glyph stay at
            // their natural width so a long project name is what truncates,
            // keeping the row to one line.
            Group {
                if showsDueTime, let dueDate = task.dueDate {
                    dueTimeLabel(for: dueDate)
                } else if isOverdue {
                    Text("Overdue", bundle: .module)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.semanticDangerText)
                } else if let dueDate = task.dueDate {
                    Text(DueDateFormatter.compact(dueDate, relativeTo: now, calendar: calendar))
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(palette.textSecondary)
                }

                if let checklistProgress {
                    TaskRowChecklistProgress(progress: checklistProgress)
                }

                if task.hasRelations {
                    linkGlyph
                }

                if let syncStatus {
                    VikuPendingSyncIndicator(status: syncStatus)
                }
            }
            .fixedSize(horizontal: true, vertical: false)

            if inlineLabels, !task.labels.isEmpty {
                labelChips
            }
        }
        .lineLimit(1)
    }

    private func dueTimeLabel(for dueDate: Date) -> some View {
        let due = DueDateFormatter.compactWithTime(dueDate, relativeTo: now, calendar: calendar)
        return Text(verbatim: due)
            .font(.system(size: 12.5, weight: isOverdue ? .semibold : .regular))
            .foregroundStyle(isOverdue ? palette.semanticDangerText : palette.textSecondary)
            .accessibilityLabel(isOverdue ? Text("Overdue, \(due)", bundle: .module) : Text(verbatim: due))
    }

    private var linkGlyph: some View {
        Image(systemName: "link")
            .font(.system(size: 11, weight: .regular))
            .foregroundStyle(palette.textTertiary)
    }

    private var labelChips: some View {
        HStack(spacing: VikuSpacing.xs + VikuSpacing.xxs) {
            ForEach(task.labels.prefix(Self.labelDisplayLimit)) { label in
                VikuLabelChip(label: label)
            }

            let remaining = task.labels.count - Self.labelDisplayLimit
            if remaining > 0 {
                TaskRowExtraLabelsPill(count: remaining)
            }
        }
    }
}

private struct TaskRowChecklistProgress: View {
    let progress: RichTextChecklistProgress

    @Environment(\.vikuPalette) private var palette
    @ScaledMetric(relativeTo: .caption) private var ringSize = VikuSpacing.sm + VikuSpacing.xs
    private let ringLineWidth = VikuSpacing.xxs * 0.75

    var body: some View {
        HStack(spacing: VikuSpacing.xs) {
            ZStack {
                let ring = Circle().inset(by: ringLineWidth / 2)
                ring
                    .stroke(palette.textTertiary.opacity(0.3), lineWidth: ringLineWidth)

                if progress.completed > 0 {
                    ring
                        .trim(from: 0, to: progress.fractionCompleted)
                        .stroke(
                            progress.isComplete ? palette.semanticSuccess : palette.brand,
                            style: StrokeStyle(lineWidth: ringLineWidth, lineCap: .round),
                        )
                        .rotationEffect(.degrees(-90))
                }
            }
            .frame(width: ringSize, height: ringSize)

            Text(verbatim: "\(progress.completed.formatted())/\(progress.total.formatted())")
                .font(VikuFont.caption)
                .monospacedDigit()
                .foregroundStyle(progress.isComplete ? palette.semanticSuccessText : palette.textSecondary)
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Checklist progress", bundle: .module))
        .accessibilityValue(Text("\(progress.completed) of \(progress.total)", bundle: .module))
    }
}

private struct TaskRowExtraLabelsPill: View {
    let count: Int

    @Environment(\.vikuPalette) private var palette
    @Environment(\.vikuReferenceDate) private var referenceDate
    @Environment(\.calendar) private var calendar

    var body: some View {
        Text(verbatim: "+\(count)")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(palette.textTertiary)
            .padding(.horizontal, VikuSpacing.sm + VikuSpacing.xxs)
            .padding(.vertical, VikuSpacing.xxs)
            .background(Capsule().fill(palette.textSecondary.opacity(0.14)))
    }
}

import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuUI

struct TaskMetadataSection: View {
    let viewModel: TaskDetailViewModel
    let onEditDueDate: () -> Void
    let onOpenReminders: () -> Void
    let onEditLabels: () -> Void

    @Environment(\.vikuPalette) private var palette

    private var task: VikunjaTask {
        viewModel.task
    }

    private enum Field: String, CaseIterable {
        case dueDate
        case priority
        case reminders
        case labels

        var icon: String {
            switch self {
            case .dueDate: "calendar"
            case .priority: "flag"
            case .reminders: "bell"
            case .labels: "tag"
            }
        }

        var title: String {
            switch self {
            case .dueDate: String(localized: "Due", bundle: .module)
            case .priority: String(localized: "Priority", bundle: .module)
            case .reminders: String(localized: "Reminders", bundle: .module)
            case .labels: String(localized: "Labels", bundle: .module)
            }
        }

        var accessibilityID: String {
            "taskDetail.\(rawValue)"
        }

        func hasValue(in task: VikunjaTask) -> Bool {
            switch self {
            case .dueDate: task.dueDate != nil
            case .priority: task.priority != .unset
            case .reminders: !task.reminders.isEmpty
            case .labels: !task.labels.isEmpty
            }
        }
    }

    var body: some View {
        let populated = Field.allCases.filter { $0.hasValue(in: task) }
        let missing = Field.allCases.filter { !$0.hasValue(in: task) }

        Group {
            if populated.isEmpty {
                shortcuts(missing)
            } else {
                VStack(spacing: 0) {
                    ForEach(populated, id: \.self) { field in
                        if field != populated.first {
                            rowDivider
                        }
                        detailRow(field)
                    }
                    if !missing.isEmpty {
                        rowDivider
                        addDetailsRow(missing)
                    }
                }
                .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: VikuRadius.md))
            }
        }
        .padding(.top, VikuSpacing.lg)
    }

    @ViewBuilder
    private func detailRow(_ field: Field) -> some View {
        switch field {
        case .dueDate:
            if let dueDate = task.dueDate {
                let value = DueDateFormatter.dueLabel(dueDate)
                Button(action: onEditDueDate) {
                    InfoRow(
                        systemImage: field.icon,
                        iconColor: VikuColor.AccentTint.blue.color,
                        title: field.title,
                        value: value,
                        valueColor: !task.isDone && dueDate < Date() ? palette.semanticDangerText : nil,
                        showsChevron: true,
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(field.accessibilityID)
                .accessibilityLabel(Text(verbatim: field.title))
                .accessibilityValue(Text(verbatim: value))
            }
        case .priority:
            let value = task.priority.localizedMenuLabel
            let color = VikuColor.Priority.dot(for: task.priority) ?? palette.textSecondary
            priorityMenu {
                InfoRow(
                    systemImage: field.icon,
                    iconColor: color,
                    title: field.title,
                    value: value,
                    valueColor: color,
                    showsChevron: true,
                )
            }
            .accessibilityValue(Text(verbatim: value))
        case .reminders:
            RemindersRow(
                reminders: task.reminders,
                deliveryWarning: viewModel.reminderDeliveryWarning,
                isUpdating: viewModel.isUpdatingReminders,
                onOpen: onOpenReminders,
            )
        case .labels:
            labelsRow
        }
    }

    private var labelsRow: some View {
        let field = Field.labels
        return Button(action: onEditLabels) {
            HStack(spacing: VikuSpacing.sm) {
                Image(systemName: field.icon)
                    .foregroundStyle(palette.textSecondary)
                LabelsWrap(labels: task.labels)
                Image(systemName: "chevron.right")
                    .font(VikuFont.caption.weight(.semibold))
                    .foregroundStyle(palette.textTertiary)
            }
            .font(VikuFont.subheadline)
            .padding(.horizontal, VikuSpacing.md)
            .padding(.vertical, VikuSpacing.sm)
            .frame(minHeight: VikuSpacing.xxl)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Labels", bundle: .module))
        .accessibilityIdentifier(field.accessibilityID)
    }

    private var rowDivider: some View {
        Divider().padding(.horizontal, VikuSpacing.md)
    }

    private func addDetailsRow(_ fields: [Field]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                addDetailsLabel.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: VikuSpacing.xs)
                shortcuts(fields)
            }
            VStack(alignment: .trailing, spacing: VikuSpacing.xs) {
                addDetailsLabel.frame(maxWidth: .infinity, alignment: .leading)
                shortcuts(fields)
            }
        }
        .padding(.horizontal, VikuSpacing.sm)
        .padding(.vertical, VikuSpacing.xs)
    }

    private var addDetailsLabel: some View {
        Text("Add Details", bundle: .module)
            .font(VikuFont.footnote)
            .foregroundStyle(palette.textTertiary)
            .padding(.leading, VikuSpacing.sm)
    }

    private func shortcuts(_ fields: [Field]) -> some View {
        HStack(spacing: 0) {
            ForEach(fields, id: \.self) { field in
                switch field {
                case .dueDate:
                    shortcutButton(field, action: onEditDueDate)
                case .priority:
                    priorityMenu {
                        shortcutIcon(field)
                    }
                case .reminders:
                    shortcutButton(field, action: onOpenReminders)
                        .disabled(viewModel.isUpdatingReminders)
                case .labels:
                    shortcutButton(field, action: onEditLabels)
                }
            }
        }
    }

    private func shortcutButton(_ field: Field, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            shortcutIcon(field)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: field.title))
        .accessibilityIdentifier("\(field.accessibilityID).shortcut")
    }

    private func shortcutIcon(_ field: Field) -> some View {
        TaskComposerShortcutIcon(field.icon, font: VikuFont.body, foregroundColor: palette.textSecondary.opacity(0.82))
            .frame(minWidth: VikuSpacing.xxl - VikuSpacing.xs, minHeight: VikuSpacing.xxl)
            .contentShape(Rectangle())
    }

    private func priorityMenu(@ViewBuilder label: () -> some View) -> some View {
        let field = Field.priority
        return Menu {
            ForEach(VikunjaTask.Priority.selectable, id: \.self) { priority in
                Button {
                    Task { await viewModel.setPriority(priority) }
                } label: {
                    HStack {
                        Text(verbatim: priority.localizedMenuLabel)
                        if task.priority == priority {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                .accessibilityIdentifier("taskDetail.priority.\(priority.rawValue)")
            }
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: field.title))
        .accessibilityIdentifier(field.hasValue(in: task) ? field.accessibilityID : "\(field.accessibilityID).shortcut")
    }
}

extension VikunjaTask.Priority {
    /// `displayName` (`VikunjaCore`) is plain English; this feature's priority
    /// menus need a localized label, so it owns its own translation here
    /// rather than reaching into Core, mirroring `PriorityOption.all` in
    /// `VikuDesignSystem`'s `TaskFormControls.swift` and `Home`/`Projects`'
    /// own `TodayView`/`ProjectOverviewView`. Internal (not `private`): also
    /// used by `TaskDetailView`'s own priority menu.
    var localizedMenuLabel: String {
        switch self {
        case .unset: String(localized: "None", bundle: .module)
        case .low: String(localized: "Low", bundle: .module)
        case .medium: String(localized: "Medium", bundle: .module)
        case .high: String(localized: "High", bundle: .module)
        case .urgent, .doNow: String(localized: "Urgent", bundle: .module)
        }
    }
}

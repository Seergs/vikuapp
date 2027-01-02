import SwiftUI
import VikuDesignSystem
import VikunjaCore

/// The tasks a picker found, or a message when there are none. The picker owns
/// the search field and decides what each row shows.
public struct TaskPickerList<Row: View>: View {
    let tasks: [VikunjaTask]
    let emptyMessage: String?
    let row: (VikunjaTask) -> Row

    @Environment(\.vikuPalette) private var palette

    /// - Parameter emptyMessage: shown without tasks. `nil` leaves the list
    ///   blank, for a search that hasn't finished yet.
    public init(
        tasks: [VikunjaTask], emptyMessage: String?, @ViewBuilder row: @escaping (VikunjaTask) -> Row,
    ) {
        self.tasks = tasks
        self.emptyMessage = emptyMessage
        self.row = row
    }

    public var body: some View {
        if tasks.isEmpty {
            VStack {
                Spacer()
                if let emptyMessage {
                    Text(verbatim: emptyMessage)
                        .font(VikuFont.subheadline)
                        .foregroundStyle(palette.textTertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, VikuSpacing.md)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(tasks, rowContent: row)
        }
    }
}

/// One task in a `TaskPickerList`.
public struct TaskPickerRow: View {
    let task: VikunjaTask
    let projectTitle: String?
    let note: String?
    let systemImage: String
    let isEnabled: Bool
    let action: () -> Void

    @Environment(\.vikuPalette) private var palette

    /// - Parameters:
    ///   - note: extra context, such as why the task can't be picked.
    ///   - systemImage: a trailing symbol for what picking the task does.
    public init(
        task: VikunjaTask, projectTitle: String?, note: String? = nil, systemImage: String = "plus",
        isEnabled: Bool = true, action: @escaping () -> Void,
    ) {
        self.task = task
        self.projectTitle = projectTitle
        self.note = note
        self.systemImage = systemImage
        self.isEnabled = isEnabled
        self.action = action
    }

    private var priorityColor: Color? {
        switch task.priority {
        case .unset: nil
        case .low: VikuColor.Priority.low
        case .medium: VikuColor.Priority.medium
        case .high: VikuColor.Priority.high
        case .urgent, .doNow: VikuColor.Priority.urgent
        }
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: VikuSpacing.sm) {
                if let priorityColor {
                    Circle()
                        .fill(priorityColor)
                        .frame(width: 8, height: 8)
                }
                VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
                    Text(verbatim: task.title)
                        .font(.system(size: 15))
                        .strikethrough(task.isDone)
                        .foregroundStyle(task.isDone ? palette.textSecondary : Color.primary)
                    if let projectTitle {
                        Text(verbatim: projectTitle)
                            .font(VikuFont.caption)
                            .foregroundStyle(palette.textTertiary)
                    }
                    if let note {
                        Text(verbatim: note)
                            .font(VikuFont.caption)
                            .foregroundStyle(palette.textSecondary)
                    }
                }
                Spacer()
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isEnabled ? palette.brand : palette.textSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityValue(task.isDone ? Text("Completed", bundle: .module) : Text(verbatim: ""))
    }
}

public extension [VikunjaTask] {
    /// Open tasks before completed ones, each group in its original order.
    var openTasksFirst: [VikunjaTask] {
        filter { !$0.isDone } + filter(\.isDone)
    }
}

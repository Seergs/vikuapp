import Foundation
import VikuDesignSystem
import VikunjaCore
import VikuUI

/// User-facing wording for one field of a task conflict. Core keeps the
/// values typed; this feature decides how they read.
enum TaskConflictFieldDisplay {
    static func name(_ field: TaskConflictField) -> String {
        switch field {
        case .title: String(localized: "Title", bundle: .module)
        case .description: String(localized: "Description", bundle: .module)
        case .isDone: String(localized: "Status", bundle: .module)
        case .dueDate: String(localized: "Due Date", bundle: .module)
        case .priority: String(localized: "Priority", bundle: .module)
        case .project: String(localized: "Project", bundle: .module)
        case .reminders: String(localized: "Reminders", bundle: .module)
        }
    }

    static func value(_ field: TaskConflictField, in values: TaskConflictValues) -> String {
        switch field {
        case .title:
            nonEmpty(values.title)
        case .description:
            nonEmpty(RichText.plainText(from: values.description))
        case .isDone:
            if values.isDone {
                String(localized: "Completed", bundle: .module)
            } else {
                String(localized: "Not completed", bundle: .module)
            }
        case .dueDate:
            values.dueDate?.formatted(date: .abbreviated, time: .shortened)
                ?? String(localized: "No due date", bundle: .module)
        case .priority:
            values.priority.localizedMenuLabel
        case .project:
            values.project.title ?? String(localized: "Unavailable project", bundle: .module)
        case .reminders:
            if values.reminders.isEmpty {
                String(localized: "No reminders", bundle: .module)
            } else {
                values.reminders.map(ReminderFormatter.label(for:)).joined(separator: "\n")
            }
        }
    }

    /// Unchanged words kept around each change in a long description.
    private static let descriptionContext = 8

    /// How a text field's version differs from the original; `nil` for
    /// fields whose value is replaced as a whole.
    static func textDiff(
        _ field: TaskConflictField, in values: TaskConflictValues, base: TaskConflictValues,
    ) -> TaskConflictTextDiff? {
        switch field {
        case .title:
            TaskConflictTextDiff.compare(values.title, to: base.title)
        case .description:
            TaskConflictTextDiff.compare(
                RichText.plainText(from: values.description), to: RichText.plainText(from: base.description),
            ).excerpt(context: descriptionContext)
        case .isDone, .dueDate, .priority, .project, .reminders:
            nil
        }
    }

    private static func nonEmpty(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: "Empty", bundle: .module) : trimmed
    }
}

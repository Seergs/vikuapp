import Foundation
import VikunjaCore

extension TaskDetailViewModel {
    /// Follows whether this task has a conflict to review, so the banner
    /// appears and disappears as the queue changes, including after a sync
    /// or the resolution sheet settles it. Ends when the screen goes away.
    public func observeConflict() async {
        guard let conflictResolver else { return }
        do {
            for try await reference in await conflictResolver.observeConflict(taskID: task.id) {
                conflict = reference
            }
        } catch {
            // The banner is a hint; Pending Sync still lists the conflict.
            conflict = nil
        }
    }

    /// "Changed the title and the description", for the fields that need a decision.
    var conflictSummary: String? {
        guard let fields = conflict?.conflict.conflictingFields, !fields.isEmpty else { return nil }
        let formatter = ListFormatter()
        formatter.locale = Bundle.module.preferredLocalizations.first.map(Locale.init(identifier:))
        let list = formatter.string(from: fields.map(Self.conflictPhrase)) ?? ""
        return String(localized: "Changed \(list)", bundle: .module)
    }

    private static func conflictPhrase(_ field: TaskConflictField) -> String {
        switch field {
        case .title: String(localized: "the title", bundle: .module)
        case .description: String(localized: "the description", bundle: .module)
        case .isDone: String(localized: "the status", bundle: .module)
        case .dueDate: String(localized: "the due date", bundle: .module)
        case .priority: String(localized: "the priority", bundle: .module)
        case .project: String(localized: "the project", bundle: .module)
        case .reminders: String(localized: "the reminders", bundle: .module)
        }
    }
}

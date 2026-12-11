import Foundation
import GRDB
import VikunjaCore

extension MutationQueueRecord {
    /// An unresolved task field edit (a full update or a bulk intent). Unlike
    /// a Kanban conflict, it no longer owns the task row's values, so it never
    /// blocks newer work for that task.
    var isTaskEditConflict: Bool {
        entityType == .task && canDiscardConflict && (operation == .update || operation.isBulkTaskChange)
    }
}

/// Keeps conflicted task edits in step with what the person does next and
/// with what the server holds, so a conflict lists only fields that still
/// need a decision and disappears once none do.
enum TaskConflictLifecycle {
    /// A newer local edit is an explicit choice for every field it changed
    /// from `previous` (the values the person was editing): that value
    /// replaces the unresolved one in each conflicted full edit.
    static func adoptNewerEdit(
        _ payload: TaskCreateOrUpdatePayload, previous: TaskEditableFields,
        targetLocalID: UUID, accountID: UUID, db: Database,
    ) throws {
        let edited = TaskEditableFields(payload)
        let changedFields = TaskEditableField.allCases.filter { !previous.hasSameValue(as: edited, for: $0) }
        guard !changedFields.isEmpty else { return }
        try updateConflictedEdits(targetLocalID: targetLocalID, accountID: accountID, db: db) { conflicted in
            for field in changedFields {
                conflicted.adopt(field, from: payload)
            }
        }
    }

    /// Same as `adoptNewerEdit`, for the single field a bulk change sets.
    static func adoptNewerBulkChange(
        _ change: TaskBulkChange, targetLocalID: UUID, accountID: UUID, db: Database,
    ) throws {
        try updateConflictedEdits(targetLocalID: targetLocalID, accountID: accountID, db: db) { conflicted in
            switch change {
            case let .completion(isDone): conflicted.isDone = isDone
            case let .dueDate(date): conflicted.dueDate = date
            }
        }
    }

    /// Clears the conflict flag of every task edit that no longer conflicts
    /// with the latest known server version, for example after a newer edit
    /// pushed the same value or the server was changed back. A cleared edit
    /// drains normally: it merges, or is acknowledged if already applied.
    /// Returns whether any flag was cleared.
    @discardableResult
    static func reevaluate(accountID: UUID, db: Database) throws -> Bool {
        let conflicts = try MutationQueueRecord.filter(Column("accountID") == accountID)
            .filter(Column("needsConflictResolution") == true).fetchAll(db)
            .filter(\.isTaskEditConflict)
        var cleared = false
        for var item in conflicts {
            guard let row = try TaskRecord.fetchOne(db, key: item.targetLocalID),
                  let versions = try TaskConflictReader.versions(of: item) else { continue }
            let server = try TaskEditBaseline.capture(row, db: db).fields ?? .cached(row, db: db)
            if case .conflict = TaskEditMerge.merge(base: versions.base, local: versions.local, server: server) {
                continue
            }
            item.needsConflictResolution = false
            try item.update(db)
            cleared = true
        }
        return cleared
    }

    private static func updateConflictedEdits(
        targetLocalID: UUID, accountID: UUID, db: Database,
        _ change: (inout TaskCreateOrUpdatePayload) -> Void,
    ) throws {
        let conflicts = try MutationQueueRecord.filter(Column("accountID") == accountID)
            .filter(Column("targetLocalID") == targetLocalID)
            .filter(Column("operation") == MutationOperation.update.rawValue)
            .filter(Column("needsConflictResolution") == true).fetchAll(db)
            .filter(\.isTaskEditConflict)
        for var item in conflicts {
            var payload = try KanbanLocalMutations.decode(TaskCreateOrUpdatePayload.self, item: item)
            change(&payload)
            item.payload = try KanbanLocalMutations.encode(payload)
            try item.update(db)
        }
    }
}

extension TaskCreateOrUpdatePayload {
    mutating func adopt(_ field: TaskEditableField, from other: Self) {
        switch field {
        case .title: title = other.title
        case .description: description = other.description
        case .isDone: isDone = other.isDone
        case .dueDate: dueDate = other.dueDate
        case .priority: priority = other.priority
        case .project: projectLocalID = other.projectLocalID
        case .reminders: reminders = other.reminders
        }
    }
}

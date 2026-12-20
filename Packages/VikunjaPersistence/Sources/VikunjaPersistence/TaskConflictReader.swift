import Foundation
import GRDB
import VikunjaCore

/// Builds the field-by-field detail of a conflicted task edit from data that
/// is already local: the queued edit and its base live in the queue row, and
/// the server version is the cached task row. Uses the same normalized
/// comparison as `TaskEditMerge`, so the detail matches the drain's verdict.
enum TaskConflictReader {
    static func conflict(operationID: Int64, accountID: UUID, db: Database) throws -> TaskConflict? {
        guard let item = try MutationQueueRecord.fetchOne(db, key: operationID),
              item.accountID == accountID, item.entityType == .task, item.needsConflictResolution,
              item.taskUnavailable != true,
              let row = try TaskRecord.fetchOne(db, key: item.targetLocalID),
              let (base, local) = try versions(of: item) else { return nil }
        // A newer queued edit was made against the server version, so its base
        // is that version; the row may already show the newer edit's values.
        let server = try TaskEditBaseline.capture(row, db: db).fields ?? .cached(row, db: db)
        var changes: [TaskConflictField: TaskConflictFieldChange] = [:]
        for field in TaskEditableField.allCases {
            let localChanged = !local.hasSameValue(as: base, for: field)
            let serverChanged = !server.hasSameValue(as: base, for: field)
            let change: TaskConflictFieldChange = switch (localChanged, serverChanged) {
            case (true, true): local.hasSameValue(as: server, for: field) ? .applied : .conflict
            case (true, false): .local
            case (false, true): .server
            case (false, false): .unchanged
            }
            changes[field.conflictField] = change
        }
        return try TaskConflict(
            taskID: row.remoteID.map(EntityID.remote) ?? .local(row.localID),
            base: values(base, db: db),
            local: values(local, db: db),
            server: values(server, db: db),
            changes: changes,
        )
    }

    /// The oldest resolvable conflicted edit of task `taskID`, if any.
    static func reference(taskID: EntityID, accountID: UUID, db: Database) throws -> TaskConflictReference? {
        let row: TaskRecord? = switch taskID {
        case let .local(localID):
            try TaskRecord.fetchOne(db, key: localID)
        case let .remote(remoteID):
            try TaskRecord.filter(Column("accountID") == accountID)
                .filter(Column("remoteID") == remoteID).fetchOne(db)
        }
        guard let row, row.accountID == accountID else { return nil }
        let conflicts = try MutationQueueRecord.filter(Column("accountID") == accountID)
            .filter(Column("targetLocalID") == row.localID)
            .filter(Column("needsConflictResolution") == true)
            .order(Column("id")).fetchAll(db)
            .filter(\.isTaskEditConflict)
        for item in conflicts {
            if let id = item.id, let conflict = try conflict(operationID: id, accountID: accountID, db: db) {
                return TaskConflictReference(operationID: id, conflict: conflict)
            }
        }
        return nil
    }

    static func versions(
        of item: MutationQueueRecord,
    ) throws -> (base: TaskEditableFields, local: TaskEditableFields)? {
        if item.operation == .update {
            let payload = try KanbanLocalMutations.decode(TaskCreateOrUpdatePayload.self, item: item)
            return payload.baseFields.map { ($0, TaskEditableFields(payload)) }
        }
        if item.operation.isBulkTaskChange {
            let intent = try TaskBulkIntent(item: item)
            return intent.baseFields.map { ($0, $0.applying(intent.change)) }
        }
        return nil
    }

    private static func values(_ fields: TaskEditableFields, db: Database) throws -> TaskConflictValues {
        let project = try ProjectRecord.fetchOne(db, key: fields.projectLocalID)
        return TaskConflictValues(
            title: fields.title,
            description: fields.description,
            isDone: fields.isDone,
            dueDate: fields.dueDate,
            priority: VikunjaTask.Priority(rawValue: fields.priority) ?? .unset,
            project: TaskConflictProject(
                id: project?.remoteID.map(EntityID.remote) ?? .local(fields.projectLocalID),
                title: project?.title,
            ),
            reminders: fields.reminders,
        )
    }
}

extension TaskEditableField {
    init(_ field: TaskConflictField) {
        self = switch field {
        case .title: .title
        case .description: .description
        case .isDone: .isDone
        case .dueDate: .dueDate
        case .priority: .priority
        case .project: .project
        case .reminders: .reminders
        }
    }

    var conflictField: TaskConflictField {
        switch self {
        case .title: .title
        case .description: .description
        case .isDone: .isDone
        case .dueDate: .dueDate
        case .priority: .priority
        case .project: .project
        case .reminders: .reminders
        }
    }
}

import Foundation
import GRDB
import VikunjaCore

/// Account-bound task conflict resolution. A choice rewrites the stored edit
/// so the normal three-way merge agrees with it, then the regular drain sends
/// or drops the edit: keeping the server value makes the local value equal to
/// it, and keeping the local value rebases that field onto the server value,
/// leaving a local-only change.
public struct OfflineTaskConflictResolver: TaskConflictResolving {
    private let localStore: LocalStore
    private let accountID: UUID
    private let syncTrigger: SyncTriggering
    private let syncRequester: SyncRequesting

    public init(
        localStore: LocalStore, accountID: UUID, syncTrigger: SyncTriggering, syncRequester: SyncRequesting,
    ) {
        self.localStore = localStore
        self.accountID = accountID
        self.syncTrigger = syncTrigger
        self.syncRequester = syncRequester
    }

    public func conflict(operationID id: Int64) async throws -> TaskConflict? {
        try await localStore.read { db in
            try TaskConflictReader.conflict(operationID: id, accountID: accountID, db: db)
        }
    }

    public func observeConflict(taskID: EntityID) async -> AsyncThrowingStream<TaskConflictReference?, Error> {
        await localStore.observeTaskConflict(taskID: taskID, accountID: accountID)
    }

    public func refreshConflict(operationID id: Int64) async throws -> TaskConflict? {
        do {
            try await syncTrigger.refresh(scope: .account)
        } catch is SyncConflictsPending {
            // The pull completed while this conflict is still open.
        } catch is SyncIncompleteError {
            // Expected while this conflict is open; the pull still ran.
        }
        return try await localStore.read { db in
            try UnavailableTaskRecovery.checkConflictTarget(operationID: id, accountID: accountID, db: db)
            return try TaskConflictReader.conflict(operationID: id, accountID: accountID, db: db)
        }
    }

    public func resolveConflict(
        operationID id: Int64, seen: TaskConflict, choices: [TaskConflictField: TaskConflictSide],
    ) async throws -> TaskConflict? {
        let changed = try await localStore.write { db -> TaskConflict? in
            try UnavailableTaskRecovery.checkConflictTarget(operationID: id, accountID: accountID, db: db)
            guard let current = try TaskConflictReader.conflict(operationID: id, accountID: accountID, db: db) else {
                return nil
            }
            guard current == seen else { return current }
            try Self.apply(choices, to: current, operationID: id, db: db)
            try TaskConflictLifecycle.reevaluate(accountID: accountID, db: db)
            return nil
        }
        if changed == nil {
            await syncRequester.requestSync()
        }
        return changed
    }

    private static func apply(
        _ choices: [TaskConflictField: TaskConflictSide], to conflict: TaskConflict, operationID id: Int64,
        db: Database,
    ) throws {
        guard var item = try MutationQueueRecord.fetchOne(db, key: id),
              let row = try TaskRecord.fetchOne(db, key: item.targetLocalID) else { return }
        let server = try TaskEditBaseline.capture(row, db: db).fields ?? .cached(row, db: db)
        let decisions = choices.filter { conflict.change(for: $0.key) == .conflict }
            .map { (field: TaskEditableField($0.key), side: $0.value) }
        guard !decisions.isEmpty else { return }

        if item.operation.isBulkTaskChange {
            var intent = try TaskBulkIntent(item: item)
            // A bulk change sets one field, so keeping the server value drops it.
            guard decisions.allSatisfy({ $0.side == .local }), var base = intent.baseFields else {
                try item.delete(db)
                return
            }
            for decision in decisions {
                base.adopt(decision.field, from: server)
            }
            intent.baseFields = base
            item.payload = try intent.encodedPayload()
            try item.update(db)
            try showLocalValues(of: TaskEditableFields.cached(row, db: db).applying(intent.change), row: row, db: db)
            return
        }

        var payload = try KanbanLocalMutations.decode(TaskCreateOrUpdatePayload.self, item: item)
        guard var base = payload.baseFields else { return }
        for decision in decisions {
            switch decision.side {
            case .server: payload.adopt(decision.field, from: server)
            case .local: base.adopt(decision.field, from: server)
            }
        }
        payload.baseFields = base
        item.payload = try KanbanLocalMutations.encode(payload)
        try item.update(db)
        let kept = decisions.filter { $0.side == .local }.map(\.field)
        if !kept.isEmpty {
            var shown = try TaskEditableFields.cached(row, db: db)
            let local = TaskEditableFields(payload)
            for field in kept {
                shown.adopt(field, from: local)
            }
            try showLocalValues(of: shown, row: row, db: db)
        }
    }

    /// While a conflict is open the cached row shows the server version.
    /// Once a local value is kept, the row shows it until the push lands, as
    /// it does for any queued edit. A newer queued edit already owns the row.
    private static func showLocalValues(of fields: TaskEditableFields, row: TaskRecord, db: Database) throws {
        let newerEdits = try MutationQueueRecord.filter(Column("accountID") == row.accountID)
            .filter(Column("entityType") == MutationEntityType.task.rawValue)
            .filter(Column("targetLocalID") == row.localID)
            .filter(Column("needsConflictResolution") == false).fetchAll(db)
            .filter { $0.operation == .update || $0.operation.isBulkTaskChange }
        guard newerEdits.isEmpty else { return }
        var updated = row
        updated.title = fields.title
        updated.description = fields.description
        updated.isDone = fields.isDone
        updated.dueDate = fields.dueDate
        updated.priority = fields.priority
        if updated.projectLocalID != fields.projectLocalID {
            updated.identifier = nil
        }
        updated.projectLocalID = fields.projectLocalID
        try updated.save(db)
        if updated.isDone != row.isDone || updated.projectLocalID != row.projectLocalID {
            try KanbanLocalMutations.applyCompletion(updated, db: db)
        }
        if try fields.reminders != TaskEditableFields.cached(row, db: db).reminders {
            try TaskReminderRecord.replace(
                for: row.localID, accountID: row.accountID, reminders: fields.reminders, db: db,
            )
        }
    }
}

private extension TaskEditableFields {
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

private extension TaskCreateOrUpdatePayload {
    mutating func adopt(_ field: TaskEditableField, from fields: TaskEditableFields) {
        switch field {
        case .title: title = fields.title
        case .description: description = fields.description
        case .isDone: isDone = fields.isDone
        case .dueDate: dueDate = fields.dueDate
        case .priority: priority = fields.priority
        case .project: projectLocalID = fields.projectLocalID
        case .reminders: reminders = fields.reminders
        }
    }
}

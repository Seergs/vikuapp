import Foundation
import GRDB
import VikunjaCore

/// A task or project's queue entry for going into or out of the trash. There
/// is at most one per item: undoing or repeating a deletion changes that
/// entry instead of adding another.
enum TrashQueue {
    static func queueDeletion(
        entityType: MutationEntityType, localID: UUID, remoteID: Int, accountID: UUID, db: Database,
    ) throws {
        if var existing = try entry(entityType: entityType, remoteID: remoteID, accountID: accountID, db: db) {
            // The restore may have reached the server or not, so what's known
            // about the earlier deletion (`isSent`) stays as it is.
            guard existing.operation == .restore else { return }
            existing.operation = .delete
            existing.resetFailure()
            try existing.update(db)
            return
        }
        var item = try MutationQueueRecord(
            id: nil, accountID: accountID, entityType: entityType, operation: .delete, targetLocalID: localID,
            payload: KanbanLocalMutations.encode(TrashablePayload(remoteID: remoteID)), createdAt: Date(),
            retryCount: 0, lastError: nil, status: .pending, needsConflictResolution: false,
        )
        try item.insert(db)
    }

    static func queueRestore(
        entityType: MutationEntityType, remoteID: Int, accountID: UUID, db: Database,
    ) throws {
        if var existing = try entry(entityType: entityType, remoteID: remoteID, accountID: accountID, db: db) {
            let payload = try SyncEngine.decode(TrashablePayload.self, from: existing.payload)
            if existing.operation == .delete, payload?.isSent != true {
                // The server never heard of the deletion.
                try existing.delete(db)
                return
            }
            existing.operation = .restore
            existing.resetFailure()
            try existing.update(db)
            return
        }
        let localID = switch entityType {
        case .task: try TaskRecord.filter(Column("accountID") == accountID)
            .filter(Column("remoteID") == remoteID).fetchOne(db)?.localID
        case .project: try ProjectRecord.filter(Column("accountID") == accountID)
            .filter(Column("remoteID") == remoteID).fetchOne(db)?.localID
        case .quickAddSettings, .filter, .label, .comment: nil as UUID?
        }
        // Nothing is queued, so the deletion already reached the server.
        var item = try MutationQueueRecord(
            id: nil, accountID: accountID, entityType: entityType, operation: .restore,
            targetLocalID: localID ?? UUID(),
            payload: KanbanLocalMutations.encode(TrashablePayload(remoteID: remoteID, isSent: true)),
            createdAt: Date(), retryCount: 0, lastError: nil, status: .pending, needsConflictResolution: false,
        )
        try item.insert(db)
    }

    /// Records that a deletion is about to be sent, so undoing it from now on
    /// asks the server to restore the item. Returns `nil` when the deletion
    /// was undone in the meantime.
    static func claimDeletion(_ item: MutationQueueRecord, db: Database) throws -> MutationQueueRecord? {
        guard var current = try MutationQueueRecord.fetchOne(db, key: item.id),
              current.operation == .delete,
              var payload = try SyncEngine.decode(TrashablePayload.self, from: current.payload) else { return nil }
        payload.isSent = true
        current.payload = try KanbanLocalMutations.encode(payload)
        try current.update(db)
        return current
    }

    /// Whether `item` still asks for the same thing it did when its request
    /// was sent.
    static func isCurrent(_ item: MutationQueueRecord, db: Database) throws -> Bool {
        try MutationQueueRecord.fetchOne(db, key: item.id)?.operation == item.operation
    }

    private static func entry(
        entityType: MutationEntityType, remoteID: Int, accountID: UUID, db: Database,
    ) throws -> MutationQueueRecord? {
        try MutationQueueRecord.filter(Column("accountID") == accountID)
            .filter(Column("entityType") == entityType.rawValue)
            .filter([MutationOperation.delete.rawValue, MutationOperation.restore.rawValue]
                .contains(Column("operation")))
            .fetchAll(db)
            .first { try SyncEngine.decode(TrashablePayload.self, from: $0.payload)?.remoteID == remoteID }
    }
}

extension MutationQueueRecord {
    /// Restores go first because other work may be waiting for them, and
    /// deletions last so that work queued before them still uploads.
    var trashDrainOrder: Int {
        switch operation {
        case .restore: 0
        case .delete: 2
        default: 1
        }
    }
}

private extension MutationQueueRecord {
    mutating func resetFailure() {
        status = .pending
        retryCount = 0
        lastError = nil
        failureDetails = nil
    }
}

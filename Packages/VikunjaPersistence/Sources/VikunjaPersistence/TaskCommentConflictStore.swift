import Foundation
import GRDB
import VikunjaCore

extension MutationQueueRecord {
    /// An unresolved comment edit. While it is open the cached row shows the
    /// server's text and this item holds the person's, except for a comment
    /// deleted on the server, whose row keeps the person's text.
    var isCommentEditConflict: Bool {
        entityType == .comment && operation == .update && canDiscardConflict
    }
}

/// Compares queued comment edits with the server and settles the ones that
/// need a person's decision.
enum TaskCommentConflictStore {
    enum Verdict: Equatable {
        /// The server still holds the text the edit started from.
        case send
        /// The server already holds the edited text; the edit is done.
        case settled
        /// A person has to choose.
        case conflicted
    }

    /// Compares `item` with the server's version of the comment (`nil` when
    /// the server no longer has it) and stores the outcome.
    static func compare(
        _ item: MutationQueueRecord, row: TaskCommentRecord, server: TaskComment?, db: Database,
    ) throws -> Verdict {
        var payload = try KanbanLocalMutations.decode(TaskCommentUpdatePayload.self, item: item)
        guard let server else {
            payload.isDeletedOnServer = true
            try show(payload.text, in: row, db: db)
            try flag(item, payload: payload, db: db)
            return .conflicted
        }
        payload.isDeletedOnServer = nil
        if server.comment == payload.text {
            try save(server, over: row, db: db)
            try item.delete(db)
            return .settled
        }
        guard let base = payload.baseText, base != server.comment else {
            if item.needsConflictResolution {
                try reopen(item, payload: payload, row: row, db: db)
            }
            return .send
        }
        try save(server, over: row, db: db)
        try flag(item, payload: payload, db: db)
        return .conflicted
    }

    static func conflict(operationID: Int64, accountID: UUID, db: Database) throws -> TaskCommentConflict? {
        guard let item = try MutationQueueRecord.fetchOne(db, key: operationID),
              item.accountID == accountID, item.isCommentEditConflict,
              let row = try TaskCommentRecord.fetchOne(db, key: item.targetLocalID),
              let task = try TaskRecord.fetchOne(db, key: row.taskLocalID) else { return nil }
        let payload = try KanbanLocalMutations.decode(TaskCommentUpdatePayload.self, item: item)
        return TaskCommentConflict(
            taskID: task.remoteID.map(EntityID.remote) ?? .local(task.localID),
            commentID: row.remoteID.map(EntityID.remote) ?? .local(row.localID),
            base: payload.baseText,
            local: payload.text,
            server: payload.isDeletedOnServer == true ? .deleted : .text(row.comment),
        )
    }

    static func references(
        taskID: EntityID, accountID: UUID, db: Database,
    ) throws -> [TaskCommentConflictReference] {
        try MutationQueueRecord.filter(Column("accountID") == accountID)
            .filter(Column("entityType") == MutationEntityType.comment.rawValue)
            .filter(Column("needsConflictResolution") == true)
            .order(Column("id")).fetchAll(db)
            .compactMap { item in
                guard let id = item.id,
                      let conflict = try conflict(operationID: id, accountID: accountID, db: db),
                      try belongs(item, to: taskID, db: db) else { return nil }
                return TaskCommentConflictReference(operationID: id, conflict: conflict)
            }
    }

    /// Drops the local text. The row already shows the server's text; a
    /// comment the server deleted goes away with it.
    static func keepServerVersion(_ item: MutationQueueRecord, db: Database) throws {
        let payload = try KanbanLocalMutations.decode(TaskCommentUpdatePayload.self, item: item)
        if payload.isDeletedOnServer == true {
            _ = try TaskCommentRecord.deleteOne(db, key: item.targetLocalID)
        }
        try item.delete(db)
    }

    /// Queues the local text again, now written on top of the server's text
    /// the person compared it with.
    static func keepLocalVersion(_ item: MutationQueueRecord, db: Database) throws {
        guard let row = try TaskCommentRecord.fetchOne(db, key: item.targetLocalID) else { return }
        var payload = try KanbanLocalMutations.decode(TaskCommentUpdatePayload.self, item: item)
        payload.baseText = row.comment
        try reopen(item, payload: payload, row: row, db: db)
    }

    private static func belongs(_ item: MutationQueueRecord, to taskID: EntityID, db: Database) throws -> Bool {
        guard let comment = try TaskCommentRecord.fetchOne(db, key: item.targetLocalID),
              let task = try TaskRecord.fetchOne(db, key: comment.taskLocalID) else { return false }
        return switch taskID {
        case let .local(localID): task.localID == localID
        case let .remote(remoteID): task.remoteID == remoteID
        }
    }

    private static func flag(_ item: MutationQueueRecord, payload: TaskCommentUpdatePayload, db: Database) throws {
        try update(item, payload: payload, needsConflictResolution: true, db: db)
    }

    private static func reopen(
        _ item: MutationQueueRecord, payload: TaskCommentUpdatePayload, row: TaskCommentRecord, db: Database,
    ) throws {
        try show(payload.text, in: row, db: db)
        try update(item, payload: payload, needsConflictResolution: false, db: db)
    }

    private static func update(
        _ item: MutationQueueRecord, payload: TaskCommentUpdatePayload, needsConflictResolution: Bool, db: Database,
    ) throws {
        // A download that brings nothing new leaves the queue untouched.
        let stored = try KanbanLocalMutations.decode(TaskCommentUpdatePayload.self, item: item)
        guard stored != payload || item.needsConflictResolution != needsConflictResolution else { return }
        var item = item
        item.payload = try KanbanLocalMutations.encode(payload)
        item.needsConflictResolution = needsConflictResolution
        // An earlier failed attempt no longer describes this edit.
        item.status = .pending
        item.lastError = nil
        item.failureDetails = nil
        item.retryCount = 0
        try item.update(db)
    }

    private static func show(_ text: String, in row: TaskCommentRecord, db: Database) throws {
        guard row.comment != text else { return }
        var row = row
        row.comment = text
        row.updated = Date()
        try row.save(db)
    }

    private static func save(_ server: TaskComment, over row: TaskCommentRecord, db: Database) throws {
        try SyncEngine.saveComment(
            server, localID: row.localID, accountID: row.accountID, taskLocalID: row.taskLocalID, db: db,
        )
    }
}

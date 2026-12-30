import Foundation
import GRDB
import VikunjaCore

/// Local-first `TaskCommentRepositoryProtocol`. Attachment metadata has a
/// separate read cache; file transfers remain online-only.
/// Reads only query the local comment cache; the screen explicitly
/// requests a thread refresh through the account coordinator. Writes are applied locally and
/// queued as their own `.comment` mutations, which
/// `SyncEngine.drainCommentMutations()` replays once the task itself has a
/// remote id.
public actor OfflineTaskCommentRepository: TaskCommentRepositoryProtocol {
    private let localStore: LocalStore
    private let accountID: UUID
    private let syncRequester: SyncRequesting
    /// The signed-in user, used only as the author on a comment created
    /// offline — the server replaces it with the real one when the queued
    /// create drains. Optional because the app may not have cached a current
    /// user yet (e.g. first launch with no connection).
    private let currentUser: User?

    public init(
        localStore: LocalStore,
        accountID: UUID,
        syncRequester: SyncRequesting,
        currentUser: User? = nil,
    ) {
        self.localStore = localStore
        self.accountID = accountID
        self.syncRequester = syncRequester
        self.currentUser = currentUser
    }

    public func fetchComments(taskID: EntityID) async throws -> [TaskComment] {
        try await fetchCommentSnapshot(taskID: taskID).comments
    }

    public func fetchCommentSnapshot(taskID: EntityID) async throws -> TaskCommentSnapshot {
        try await localStore.read { db in
            guard let task = try Self.findTaskRow(matching: taskID, accountID: self.accountID, db: db) else {
                throw VikunjaError.notFound
            }
            let rows = try Self.accountRows(self.accountID, db: db)
                .filter { $0.taskLocalID == task.localID }
                .sorted(by: Self.precedes)
            let aliases = rows.compactMap { row in
                row.remoteID.map { (EntityID.local(row.localID), EntityID.remote($0)) }
            }
            let coverage = try TaskCommentSyncRecord
                .filter(Column("accountID") == self.accountID && Column("taskLocalID") == task.localID)
                .fetchOne(db)
            return TaskCommentSnapshot(
                comments: rows.map(Self.comment(from:)), lastSuccessfulDownloadAt: coverage?.lastSuccessfulDownloadAt,
                isLocalOnly: task.remoteID == nil,
                aliases: Dictionary(aliases, uniquingKeysWith: { first, _ in first }),
            )
        }
    }

    public func addComment(_ text: String, toTask taskID: EntityID) async throws -> TaskComment {
        let localID = UUID()
        let now = Date()
        let author = currentUser ?? User(id: 0, username: "")
        try await localStore.write { db in
            guard let taskRow = try Self.findTaskRow(matching: taskID, accountID: self.accountID, db: db) else {
                throw VikunjaError.notFound
            }
            try TaskCommentRecord(
                localID: localID,
                accountID: self.accountID,
                remoteID: nil,
                taskLocalID: taskRow.localID,
                comment: text,
                authorID: author.id,
                authorUsername: author.username,
                authorName: author.name,
                authorEmail: author.email,
                created: now,
                updated: now,
            ).insert(db)
            try Self.enqueue(
                operation: .create,
                targetLocalID: localID,
                accountID: self.accountID,
                payload: TaskCommentCreatePayload(taskLocalID: taskRow.localID, text: text),
                db: db,
            )
        }
        await triggerDrainIfOnline()
        return try await readComment(id: .local(localID))
    }

    public func updateComment(
        _ commentID: EntityID,
        text: String,
        onTask taskID: EntityID,
    ) async throws -> TaskComment {
        try await saveEdit(of: commentID, text: text, originalText: nil)
    }

    public func updateComment(
        _ commentID: EntityID,
        text: String,
        replacing originalText: String,
        onTask taskID: EntityID,
    ) async throws -> TaskComment {
        try await saveEdit(of: commentID, text: text, originalText: originalText)
    }

    private func saveEdit(
        of commentID: EntityID, text: String, originalText: String?,
    ) async throws -> TaskComment {
        try await localStore.write { db in
            let rows = try Self.accountRows(self.accountID, db: db)
            guard var row = Self.findRow(matching: commentID, in: rows) else { throw VikunjaError.notFound }
            if row.remoteID == nil {
                row.comment = text
                row.updated = Date()
                try row.save(db)
                // The comment's original create is still queued (or failed but
                // retryable) — that is the mutation this edit has to update in
                // place, since a bare `update` can't address a server row yet.
                try Self.coalesce(
                    operation: .create,
                    targetLocalID: row.localID,
                    accountID: self.accountID,
                    payload: TaskCommentCreatePayload(taskLocalID: row.taskLocalID, text: text),
                    db: db,
                )
            } else {
                try Self.queueUpdate(of: row, text: text, originalText: originalText, db: db)
            }
        }
        await triggerDrainIfOnline()
        return try await readComment(id: commentID)
    }

    public func deleteComment(_ commentID: EntityID, fromTask taskID: EntityID) async throws {
        try await localStore.write { db in
            let rows = try Self.accountRows(self.accountID, db: db)
            guard let row = Self.findRow(matching: commentID, in: rows) else { throw VikunjaError.notFound }

            // Any create/update still pending against this comment is moot
            // once it's being deleted.
            let isDeletedOnServer = try Self.queuedUpdate(of: row, db: db)
                .map { try KanbanLocalMutations.decode(TaskCommentUpdatePayload.self, item: $0) }?
                .isDeletedOnServer == true
            try MutationQueueRecord.fetchAll(db)
                .filter {
                    $0.accountID == self.accountID && $0.entityType == .comment
                        && $0.targetLocalID == row.localID
                        && ($0.status == .pending || $0.status == .failed)
                }
                .forEach { try $0.delete(db) }

            guard let remoteID = row.remoteID, !isDeletedOnServer else {
                // Never synced, or already deleted there: nothing to send.
                try row.delete(db)
                return
            }
            try row.delete(db)
            try Self.enqueue(
                operation: .delete,
                targetLocalID: row.localID,
                accountID: self.accountID,
                payload: TaskCommentDeletePayload(taskLocalID: row.taskLocalID, remoteID: remoteID),
                db: db,
            )
        }
        await triggerDrainIfOnline()
    }

    private func triggerDrainIfOnline() async {
        await syncRequester.requestSync()
    }

    private func readComment(id: EntityID) async throws -> TaskComment {
        try await localStore.read { db in
            let rows = try Self.accountRows(self.accountID, db: db)
            guard let row = Self.findRow(matching: id, in: rows) else { throw VikunjaError.notFound }
            return Self.comment(from: row)
        }
    }

    private static func accountRows(_ accountID: UUID, db: Database) throws -> [TaskCommentRecord] {
        try TaskCommentRecord.fetchAll(db).filter { $0.accountID == accountID }
    }

    private static func findTaskRow(matching id: EntityID, accountID: UUID, db: Database) throws -> TaskRecord? {
        let rows = try TaskRecord.fetchAll(db).filter { $0.accountID == accountID }
        switch id {
        case let .local(localID): return rows.first { $0.localID == localID }
        case let .remote(remoteID): return rows.first { $0.remoteID == remoteID }
        }
    }

    private static func findRow(matching id: EntityID, in rows: [TaskCommentRecord]) -> TaskCommentRecord? {
        switch id {
        case let .local(localID): rows.first { $0.localID == localID }
        case let .remote(remoteID): rows.first { $0.remoteID == remoteID }
        }
    }

    private static func precedes(_ lhs: TaskCommentRecord, _ rhs: TaskCommentRecord) -> Bool {
        // Vikunja can return fractions on create but whole seconds on reads.
        // Compare at their shared precision so an edit acknowledgement cannot
        // move a comment ahead of an earlier comment in the same second.
        let lhsSecond = lhs.created.timeIntervalSince1970.rounded(.down)
        let rhsSecond = rhs.created.timeIntervalSince1970.rounded(.down)
        if lhsSecond != rhsSecond {
            return lhsSecond < rhsSecond
        }
        switch (lhs.remoteID, rhs.remoteID) {
        case let (lhsID?, rhsID?) where lhsID != rhsID:
            return lhsID < rhsID
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil) where lhs.created != rhs.created:
            // Unsynced comments still have comparable local timestamps.
            return lhs.created < rhs.created
        default:
            return lhs.localID.uuidString < rhs.localID.uuidString
        }
    }

    private static func comment(from row: TaskCommentRecord) -> TaskComment {
        TaskComment(
            id: row.remoteID.map(EntityID.remote) ?? .local(row.localID),
            comment: row.comment,
            author: User(
                id: row.authorID,
                username: row.authorUsername,
                name: row.authorName,
                email: row.authorEmail,
            ),
            created: row.created,
            updated: row.updated,
        )
    }

    private static func enqueue(
        operation: MutationOperation,
        targetLocalID: UUID,
        accountID: UUID,
        payload: some Encodable,
        db: Database,
    ) throws {
        var item = try MutationQueueRecord(
            id: nil,
            accountID: accountID,
            entityType: .comment,
            operation: operation,
            targetLocalID: targetLocalID,
            payload: Self.encode(payload),
            createdAt: Date(),
            retryCount: 0,
            lastError: nil,
            status: .pending,
            needsConflictResolution: false,
        )
        try item.insert(db)
    }

    private static func queuedUpdate(of row: TaskCommentRecord, db: Database) throws -> MutationQueueRecord? {
        try MutationQueueRecord.fetchAll(db).first {
            $0.accountID == row.accountID && $0.entityType == .comment && $0.targetLocalID == row.localID
                && ($0.status == .pending || $0.status == .failed) && $0.operation == .update
        }
    }

    /// Queues an edit together with the server text it started from. An edit
    /// that is still queued keeps its own starting text, because the row
    /// already shows local text by then.
    ///
    /// Editing a conflicted comment settles the conflict only if the person
    /// was looking at the server's text. An editor opened before the conflict,
    /// or on a comment the server deleted, just updates the saved text.
    private static func queueUpdate(
        of row: TaskCommentRecord, text: String, originalText: String?, db: Database,
    ) throws {
        let queued = try queuedUpdate(of: row, db: db)
        var payload = try queued.map { try KanbanLocalMutations.decode(TaskCommentUpdatePayload.self, item: $0) }
            ?? TaskCommentUpdatePayload(
                taskLocalID: row.taskLocalID, text: text, baseText: originalText ?? row.comment,
            )
        payload.text = text
        if var queued, queued.isCommentEditConflict {
            let isDeleted = payload.isDeletedOnServer == true
            if isDeleted || (originalText ?? row.comment) != row.comment {
                queued.payload = try encode(payload)
                try queued.update(db)
                if isDeleted {
                    try show(text, in: row, db: db)
                }
                return
            }
            payload.baseText = row.comment
        }
        try show(text, in: row, db: db)
        try coalesce(
            operation: .update, targetLocalID: row.localID, accountID: row.accountID, payload: payload, db: db,
        )
    }

    private static func show(_ text: String, in row: TaskCommentRecord, db: Database) throws {
        var row = row
        row.comment = text
        row.updated = Date()
        try row.save(db)
    }

    private static func coalesce(
        operation: MutationOperation,
        targetLocalID: UUID,
        accountID: UUID,
        payload: some Encodable,
        db: Database,
    ) throws {
        let encoded = try Self.encode(payload)
        let existing = try MutationQueueRecord.fetchAll(db).first {
            $0.accountID == accountID && $0.entityType == .comment && $0.targetLocalID == targetLocalID
                && ($0.status == .pending || $0.status == .failed) && $0.operation == operation
        }
        if var existing {
            existing.payload = encoded
            existing.status = .pending
            existing.needsConflictResolution = false
            existing.lastError = nil
            existing.failureDetails = nil
            existing.retryCount = 0
            try existing.update(db)
        } else {
            try enqueue(
                operation: operation, targetLocalID: targetLocalID, accountID: accountID, payload: payload, db: db,
            )
        }
    }

    private static func encode(_ payload: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(payload)
        return String(data: data, encoding: .utf8) ?? ""
    }
}

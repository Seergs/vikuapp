import Foundation
import GRDB
import VikunjaCore

extension SyncEngine {
    /// Refreshes one task's cached comment thread from the server. Called
    /// on demand through `SyncCoordinator` rather than its periodic pass: comments are a per-task
    /// resource, and pulling every cached task's thread would turn one sync
    /// into tens or hundreds of requests.
    ///
    /// A pending local create (no remote id yet) is never removed by a pull,
    /// and a comment with a queued update keeps its local text instead of
    /// being overwritten by the server's older copy. A queued delete already
    /// removed the local row, so its remote id is skipped on the way in to
    /// stop the pull resurrecting it before the delete drains.
    ///
    /// A conflicted edit doesn't protect its row: the row follows the server
    /// and the edit is compared again, so its conflict stays current. An edit
    /// the server no longer contradicts is sent right away.
    public func pullComments(taskID: EntityID) async throws {
        guard let commentRepository else { return }
        let taskRow = try await localStore.read { db in
            let rows = try TaskRecord.fetchAll(db).filter { $0.accountID == self.accountID }
            switch taskID {
            case let .local(localID): return rows.first { $0.localID == localID }
            case let .remote(remoteID): return rows.first { $0.remoteID == remoteID }
            }
        }
        guard let taskRow, let taskRemoteID = taskRow.remoteID else { return }

        let remoteComments = try await commentRepository.fetchComments(taskID: .remote(taskRemoteID))
        try Task.checkCancellation()
        let downloadedAt = Date()
        let fetchedRemoteIDs = Set(remoteComments.compactMap(\.id.remoteValue))

        let hasEditsToSend = try await localStore.write { db -> Bool in
            try Task.checkCancellation()
            let localRows = try TaskCommentRecord.fetchAll(db)
                .filter { $0.accountID == self.accountID && $0.taskLocalID == taskRow.localID }
            let pendingItems = try MutationQueueRecord.fetchAll(db).filter {
                $0.accountID == self.accountID && $0.entityType == .comment
                    && ($0.status == .pending || $0.status == .failed)
            }
            let protectedLocalIDs = Set(pendingItems.map(\.targetLocalID))
            let hiddenRemoteIDs = Set(
                pendingItems.compactMap { item -> Int? in
                    guard item.operation == .delete else { return nil }
                    return (try? Self.decode(TaskCommentDeletePayload.self, from: item.payload))?.remoteID
                },
            )
            var localIDByRemoteID: [Int: UUID] = Dictionary(
                uniqueKeysWithValues: localRows.compactMap { row in row.remoteID.map { ($0, row.localID) } },
            )

            for comment in remoteComments {
                guard let remoteID = comment.id.remoteValue, !hiddenRemoteIDs.contains(remoteID) else { continue }
                let localID = localIDByRemoteID[remoteID] ?? UUID()
                localIDByRemoteID[remoteID] = localID
                if protectedLocalIDs.contains(localID) {
                    continue
                }
                try Self.saveComment(
                    comment, localID: localID, accountID: self.accountID, taskLocalID: taskRow.localID, db: db,
                )
            }

            for row in localRows {
                guard let remoteID = row.remoteID, !fetchedRemoteIDs.contains(remoteID) else { continue }
                guard !protectedLocalIDs.contains(row.localID), !hiddenRemoteIDs.contains(remoteID) else { continue }
                try row.delete(db)
            }
            let hasEditsToSend = try Self.compareConflicts(
                pendingItems.filter(\.isCommentEditConflict), rows: localRows, with: remoteComments, db: db,
            )
            try Task.checkCancellation()
            try TaskCommentSyncRecord(
                accountID: self.accountID, taskLocalID: taskRow.localID,
                lastSuccessfulDownloadAt: downloadedAt,
            ).save(db)
            return hasEditsToSend
        }
        if hasEditsToSend {
            try await drainCommentMutations()
        }
    }

    /// Returns whether the server stopped contradicting any of the edits.
    private static func compareConflicts(
        _ conflicts: [MutationQueueRecord], rows: [TaskCommentRecord], with remoteComments: [TaskComment],
        db: Database,
    ) throws -> Bool {
        var hasEditsToSend = false
        for item in conflicts {
            guard let row = rows.first(where: { $0.localID == item.targetLocalID }),
                  let remoteID = row.remoteID else { continue }
            let server = remoteComments.first { $0.id == .remote(remoteID) }
            if try TaskCommentConflictStore.compare(item, row: row, server: server, db: db) == .send {
                hasEditsToSend = true
            }
        }
        return hasEditsToSend
    }

    static func saveComment(
        _ comment: TaskComment, localID: UUID, accountID: UUID, taskLocalID: UUID, db: Database,
    ) throws {
        try TaskCommentRecord(
            localID: localID,
            accountID: accountID,
            remoteID: comment.id.remoteValue,
            taskLocalID: taskLocalID,
            comment: comment.comment,
            authorID: comment.author.id,
            authorUsername: comment.author.username,
            authorName: comment.author.name,
            authorEmail: comment.author.email,
            created: comment.created,
            updated: comment.updated,
        ).save(db)
    }

    // MARK: - Draining comment mutations

    /// Replays every queued comment create/update/delete, oldest first. Same
    /// `.failed`-items-retry and one-failure-doesn't-stop-the-rest behavior
    /// as every other drain. A create queued against a task that hasn't
    /// synced yet is deferred until a later pass, exactly like a task
    /// referencing an unsynced project.
    public func drainCommentMutations() async throws {
        try await drainCommentMutations(taskLocalID: nil)
    }

    /// `taskLocalID` limits the drain to one task's comments.
    func drainCommentMutations(taskLocalID: UUID?) async throws {
        guard let commentRepository else { return }
        let items = try await localStore.read { db in
            try MutationQueueRecord.fetchAll(db)
                .filter {
                    $0.accountID == self.accountID && $0.entityType == .comment
                        && ($0.status == .pending || $0.status == .failed) && !$0.needsConflictResolution
                }
                .filter { try taskLocalID == nil || TrashHolds.taskLocalID(ofComment: $0) == taskLocalID }
                .sorted { $0.createdAt < $1.createdAt }
        }
        guard !items.isEmpty else { return }
        let uploadsBeforeDeleting = await uploadsWorkBeforeDeleting()
        for item in items {
            try Task.checkCancellation()
            guard try await !isHeldByTrash(item, uploadsBeforeDeleting: uploadsBeforeDeleting) else { continue }
            _ = try await drainComment(item, repository: commentRepository)
        }
    }

    private func drainComment(
        _ item: MutationQueueRecord, repository: TaskCommentRepositoryProtocol,
    ) async throws -> DrainOutcome {
        do {
            switch item.operation {
            case .create: return try await drainCommentCreate(item, repository: repository)
            case .update: return try await drainCommentUpdate(item, repository: repository)
            case .delete: return try await drainCommentDelete(item, repository: repository)
            case .restore, .addLabel, .removeLabel, .addRelation, .removeRelation, .moveBucket, .setTaskPosition,
                 .setCompletion, .setDueDate:
                // Comment rows only ever queue create/update/delete.
                return .skipped
            }
        } catch {
            try await markFailed(item, error: error)
            return .skipped
        }
    }

    private func drainCommentCreate(
        _ item: MutationQueueRecord, repository: TaskCommentRepositoryProtocol,
    ) async throws -> DrainOutcome {
        guard let payload: TaskCommentCreatePayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        let taskRemoteID = try await localStore.read { db in
            try TaskRecord.fetchOne(db, key: payload.taskLocalID)?.remoteID
        }
        guard let taskRemoteID else {
            return .deferred // The task hasn't synced yet — retry this item on a later pass.
        }
        let created = try await repository.addComment(payload.text, toTask: .remote(taskRemoteID))
        try await applyCommentPushResult(created, deleting: item)
        return .pushed
    }

    /// Reads the thread before sending an edit, since the server accepts any
    /// text without checking what it replaces.
    private func drainCommentUpdate(
        _ item: MutationQueueRecord, repository: TaskCommentRepositoryProtocol,
    ) async throws -> DrainOutcome {
        guard let payload: TaskCommentUpdatePayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        let (taskRemoteID, commentRemoteID) = try await localStore.read { db in
            let taskRemoteID = try TaskRecord.fetchOne(db, key: payload.taskLocalID)?.remoteID
            let commentRemoteID = try TaskCommentRecord.fetchOne(db, key: item.targetLocalID)?.remoteID
            return (taskRemoteID, commentRemoteID)
        }
        guard let taskRemoteID, let commentRemoteID else {
            return .deferred // The task or comment hasn't synced yet.
        }
        let server = try await repository.fetchComments(taskID: .remote(taskRemoteID))
            .first { $0.id == .remote(commentRemoteID) }
        try Task.checkCancellation()
        let verdict = try await localStore.write { db -> TaskCommentConflictStore.Verdict? in
            // An edit saved meanwhile replaced this payload; the pass its save
            // requested compares it.
            guard let current = try MutationQueueRecord.fetchOne(db, key: item.id),
                  current.payload == item.payload, current.taskUnavailable != true,
                  let row = try TaskCommentRecord.fetchOne(db, key: item.targetLocalID) else { return nil }
            return try TaskCommentConflictStore.compare(current, row: row, server: server, db: db)
        }
        switch verdict {
        case .send: break
        case .settled: return .pushed
        case .conflicted: return .conflicted
        case nil: return .deferred
        }
        let updated = try await repository.updateComment(
            .remote(commentRemoteID), text: payload.text, onTask: .remote(taskRemoteID),
        )
        try await applyCommentPushResult(updated, deleting: item)
        return .pushed
    }

    private func drainCommentDelete(
        _ item: MutationQueueRecord, repository: TaskCommentRepositoryProtocol,
    ) async throws -> DrainOutcome {
        guard let payload: TaskCommentDeletePayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        let taskRemoteID = try await localStore.read { db in
            try TaskRecord.fetchOne(db, key: payload.taskLocalID)?.remoteID
        }
        guard let taskRemoteID else {
            return .deferred // The task hasn't synced yet.
        }
        try await repository.deleteComment(.remote(payload.remoteID), fromTask: .remote(taskRemoteID))
        try await localStore.write { db in
            if let row = try TaskCommentRecord.fetchOne(db, key: item.targetLocalID) {
                try row.delete(db)
            }
            try item.delete(db)
        }
        return .pushed
    }

    private func applyCommentPushResult(
        _ comment: TaskComment, deleting item: MutationQueueRecord,
    ) async throws {
        guard let remoteID = comment.id.remoteValue else {
            preconditionFailure("SyncEngine: a pushed comment create/update's response must carry a resolved remote id")
        }
        try await localStore.write { db in
            guard var row = try TaskCommentRecord.fetchOne(db, key: item.targetLocalID) else {
                if item.operation == .create {
                    try Self.enqueueCompensatingDelete(item, remoteID: remoteID, db: db)
                }
                try Self.completePush(item, updatedAt: comment.updated, commentText: comment.comment, db: db)
                return
            }
            row.remoteID = remoteID
            if try MutationQueueRecord.fetchOne(db, key: item.id)?.payload == item.payload {
                row.comment = comment.comment
            }
            row.authorID = comment.author.id
            row.authorUsername = comment.author.username
            row.authorName = comment.author.name
            row.authorEmail = comment.author.email
            row.created = comment.created
            row.updated = comment.updated
            try row.save(db)
            try Self.completePush(item, updatedAt: comment.updated, commentText: comment.comment, db: db)
        }
    }
}

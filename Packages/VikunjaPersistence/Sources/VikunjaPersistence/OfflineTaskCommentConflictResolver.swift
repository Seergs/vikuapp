import Foundation
import GRDB
import VikunjaCore

/// Account-bound comment conflict resolution. A choice only changes local
/// data; the regular drain then compares and sends a kept local text.
public struct OfflineTaskCommentConflictResolver: TaskCommentConflictResolving {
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

    public func conflict(operationID id: Int64) async throws -> TaskCommentConflict? {
        try await localStore.read { db in
            try TaskCommentConflictStore.conflict(operationID: id, accountID: accountID, db: db)
        }
    }

    public func observeConflicts(
        taskID: EntityID,
    ) async -> AsyncThrowingStream<[TaskCommentConflictReference], Error> {
        await localStore.observeTaskCommentConflicts(taskID: taskID, accountID: accountID)
    }

    public func refreshConflict(operationID id: Int64) async throws -> TaskCommentConflict? {
        guard let known = try await conflict(operationID: id) else { return try await currentConflict(id) }
        do {
            // The account pass notices a task that is gone; the thread
            // download that follows it updates the comment.
            try await syncTrigger.refresh(scope: .task(known.taskID))
        } catch is SyncConflictsPending {
            // The download completed while this conflict is still open.
        } catch is SyncIncompleteError {
            // Expected while other changes are queued; the download still ran.
        }
        return try await currentConflict(id)
    }

    public func resolveConflict(
        operationID id: Int64, seen: TaskCommentConflict, keeping side: TaskConflictSide,
    ) async throws -> TaskCommentConflict? {
        let remaining = try await localStore.write { db -> TaskCommentConflict? in
            try UnavailableTaskRecovery.checkConflictTarget(operationID: id, accountID: accountID, db: db)
            guard let current = try TaskCommentConflictStore.conflict(operationID: id, accountID: accountID, db: db),
                  let item = try MutationQueueRecord.fetchOne(db, key: id) else { return nil }
            guard current == seen else { return current }
            switch side {
            case .server:
                try TaskCommentConflictStore.keepServerVersion(item, db: db)
            case .local:
                guard current.server != .deleted else { return current }
                try TaskCommentConflictStore.keepLocalVersion(item, db: db)
            }
            return nil
        }
        if remaining == nil {
            await syncRequester.requestSync()
        }
        return remaining
    }

    private func currentConflict(_ id: Int64) async throws -> TaskCommentConflict? {
        try await localStore.read { db in
            try UnavailableTaskRecovery.checkConflictTarget(operationID: id, accountID: accountID, db: db)
            return try TaskCommentConflictStore.conflict(operationID: id, accountID: accountID, db: db)
        }
    }
}

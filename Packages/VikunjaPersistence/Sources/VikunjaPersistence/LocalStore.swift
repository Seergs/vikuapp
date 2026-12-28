import Foundation
import GRDB
import VikunjaCore

public enum LocalStoreError: Error, Sendable, LocalizedError {
    /// The App Group container isn't available - the App Groups entitlement
    /// is missing, or the identifier doesn't match between targets.
    case containerUnavailable
    case accountReloadInProgress

    public var errorDescription: String? {
        switch self {
        case .containerUnavailable: nil
        case .accountReloadInProgress:
            String(localized: "This account is being reloaded. Try again when it finishes.", bundle: .module)
        }
    }
}

/// Actor wrapping a GRDB `DatabasePool` (WAL mode, GRDB's default for that
/// type) around the offline-sync schema. All reads and writes to the local
/// SQLite database go through this actor, mirroring `URLSessionAPIClient`
/// being an actor rather than a class with locks.
public actor LocalStore {
    private let dbPool: DatabasePool
    private let notifications: SharedStoreNotifications
    nonisolated let executionLifecycle: DatabaseExecutionLifecycle?
    private var reloadingAccounts: Set<UUID> = []

    /// - Parameter directory: where the database file lives, created if
    ///   missing. Pass the App Group container so a widget extension can
    ///   eventually read the same database; a scratch directory works for
    ///   tests.
    public init(directory: URL, executionLifecycle: DatabaseExecutionLifecycle? = nil) throws {
        let generation = try executionLifecycle?.beginWrite()
        defer { executionLifecycle?.endWrite() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var configuration = Configuration()
        configuration.observesSuspensionNotifications = executionLifecycle != nil
        let dbPool = try DatabasePool(
            path: directory.appendingPathComponent("viku.sqlite").path, configuration: configuration,
        )
        var migrator = DatabaseMigrator()
        DatabaseMigrations.registerAll(on: &migrator)
        try executionLifecycle?.checkWrite(generation)
        try migrator.migrate(dbPool)
        self.dbPool = dbPool
        self.executionLifecycle = executionLifecycle
        self.notifications = SharedStoreNotifications(directory: directory) {
            Task {
                try? await Self.refreshObservations(in: dbPool, lifecycle: executionLifecycle)
            }
        }
    }

    public init(appGroupIdentifier: String, executionLifecycle: DatabaseExecutionLifecycle? = nil) throws {
        let directory = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier,
        )
        guard let directory else {
            throw LocalStoreError.containerUnavailable
        }
        try self.init(directory: directory, executionLifecycle: executionLifecycle)
    }

    public func read<T: Sendable>(_ value: @Sendable (Database) throws -> T) async throws -> T {
        let generation = executionLifecycle?.suspensionGeneration
        do {
            return try await dbPool.read(value)
        } catch { throw normalizedInterruption(error, since: generation) }
    }

    public func write<T: Sendable>(_ updates: @Sendable (Database) throws -> T) async throws -> T {
        try await writeTransaction(checkReloads: true, updates)
    }

    private func writeTransaction<T: Sendable>(
        checkReloads: Bool, _ updates: @Sendable (Database) throws -> T,
    ) async throws -> T {
        // Only the rare account reload pays for the snapshot guard. Its own
        // atomic replacement bypasses that guard, but still respects suspension.
        let lockedAccounts = checkReloads ? reloadingAccounts : []
        let generation = try executionLifecycle?.beginWrite()
        defer { executionLifecycle?.endWrite() }
        do {
            let result = try await dbPool.write { db in
                try Task.checkCancellation()
                try self.executionLifecycle?.checkWrite(generation)
                let before = try lockedAccounts.map { try AccountSnapshot(accountID: $0, db: db) }
                let result = try updates(db)
                let after = try lockedAccounts.map { try AccountSnapshot(accountID: $0, db: db) }
                guard before == after else { throw LocalStoreError.accountReloadInProgress }
                try Task.checkCancellation()
                try self.executionLifecycle?.checkWrite(generation)
                return result
            }
            notifications.post()
            return result
        } catch { throw normalizedInterruption(error, since: generation) }
    }

    /// Resume can miss a Darwin notification. Refresh observations explicitly;
    /// this emits no cross-process notification and cannot create a reload loop.
    public func refreshExternalChanges() async {
        try? await Self.refreshObservations(in: dbPool, lifecycle: executionLifecycle)
    }

    private static func refreshObservations(
        in pool: DatabasePool, lifecycle: DatabaseExecutionLifecycle?,
    ) async throws {
        let generation = try lifecycle?.beginWrite()
        defer { lifecycle?.endWrite() }
        try await pool.write { db in
            try lifecycle?.checkWrite(generation)
            try db.notifyChanges(in: .fullDatabase)
        }
    }

    private nonisolated func normalizedInterruption(_ error: any Error, since generation: Int?) -> any Error {
        if Task.isCancelled {
            return CancellationError()
        }
        if let lifecycle = executionLifecycle,
           lifecycle.isSuspended || lifecycle.suspensionGeneration != generation,
           let databaseError = error as? DatabaseError,
           databaseError.resultCode == .SQLITE_INTERRUPT || databaseError.resultCode == .SQLITE_ABORT {
            return CancellationError()
        }
        return error
    }

    /// The writer barrier lets previously submitted writes settle before the snapshot.
    func beginAccountReload(accountID: UUID) async throws -> AccountSnapshot {
        guard reloadingAccounts.insert(accountID).inserted else { throw LocalStoreError.accountReloadInProgress }
        do {
            return try await write { db in try AccountSnapshot(accountID: accountID, db: db) }
        } catch {
            reloadingAccounts.remove(accountID)
            throw error
        }
    }

    func endAccountReload(accountID: UUID) {
        reloadingAccounts.remove(accountID)
    }

    func replaceAccount(accountID: UUID, with snapshot: AccountSnapshot, expecting original: AccountSnapshot? = nil) async throws {
        try await writeTransaction(checkReloads: false) { db in
            try Task.checkCancellation()
            if let original, try AccountSnapshot(accountID: accountID, db: db) != original {
                throw LocalStoreError.accountReloadInProgress
            }
            try snapshot.replace(accountID: accountID, db: db)
            try Task.checkCancellation()
        }
    }

    /// Observe account content, including queued optimistic edits. Comparing
    /// account snapshots suppresses writes belonging only to another account.
    public func observeChanges(accountID: UUID) -> AsyncThrowingStream<Void, Error> {
        notifications.observe()
        let values = ValueObservation.tracking { db in
            try AccountSnapshot(accountID: accountID, db: db, includeSyncStates: false)
        }
        .removeDuplicates()
        .values(in: dbPool)
        return recoveringObservation { continuation in
            for try await _ in values {
                continuation.yield(())
            }
        }
    }

    /// The current pending-sync status of every project and task with at
    /// least one queued mutation, for one account. One-shot read, used by
    /// tests and any caller that only needs a snapshot.
    public func pendingSyncStatuses(accountID: UUID) async throws -> [SyncItemKey: SyncItemStatus] {
        try await read { db in try PendingSyncStatusReader.statuses(accountID: accountID, db: db) }
    }

    /// Streams `pendingSyncStatuses(accountID:)` on every change to the
    /// mutation queue or to the project/task rows it resolves ids against.
    /// Backed by GRDB's `ValueObservation`, so the UI's row indicators appear,
    /// clear, and turn into failures without any polling. The stream ends
    /// when the consuming task is cancelled.
    public func observePendingSyncStatuses(
        accountID: UUID,
    ) -> AsyncThrowingStream<[SyncItemKey: SyncItemStatus], Error> {
        notifications.observe()
        let observation = ValueObservation.tracking(
            regions: [Table("mutationQueueItem"), Table("project"), Table("task")],
        ) { db in
            try PendingSyncStatusReader.statuses(accountID: accountID, db: db)
        }
        .removeDuplicates()
        let values = observation.values(in: dbPool)
        return recoveringObservation { continuation in
            for try await statuses in values {
                continuation.yield(statuses)
            }
        }
    }

    /// The account's queued mutations as display-ready rows. One-shot read,
    /// used by tests; the Settings "Pending Sync" screen consumes the live
    /// stream below.
    public func pendingSyncOperations(accountID: UUID) async throws -> [PendingSyncOperation] {
        try await read { db in try PendingSyncOperationsReader.operations(accountID: accountID, db: db) }
    }

    /// Streams `pendingSyncOperations(accountID:)` on every change to the
    /// mutation queue or to any table a target title comes from. Backed by
    /// GRDB's `ValueObservation`, so a screen left open follows the queue as
    /// it drains. The stream ends when the consuming task is cancelled.
    public func observePendingSyncOperations(
        accountID: UUID,
    ) -> AsyncThrowingStream<[PendingSyncOperation], Error> {
        notifications.observe()
        let observation = ValueObservation.tracking(
            regions: [
                Table("mutationQueueItem"),
                Table("project"),
                Table("label"),
                Table("task"),
                Table("taskComment"),
            ],
        ) { db in
            try PendingSyncOperationsReader.operations(accountID: accountID, db: db)
        }
        .removeDuplicates()
        let values = observation.values(in: dbPool)
        return recoveringObservation { continuation in
            for try await operations in values {
                continuation.yield(operations)
            }
        }
    }

    /// Streams the resolvable conflict of task `taskID` whenever the queue
    /// or the cached rows it is built from change.
    public func observeTaskConflict(
        taskID: EntityID, accountID: UUID,
    ) -> AsyncThrowingStream<TaskConflictReference?, Error> {
        notifications.observe()
        let observation = ValueObservation.tracking { db in
            try TaskConflictReader.reference(taskID: taskID, accountID: accountID, db: db)
        }
        .removeDuplicates()
        let values = observation.values(in: dbPool)
        return recoveringObservation { continuation in
            for try await reference in values {
                continuation.yield(reference)
            }
        }
    }

    /// Streams the conflicted comment edits of task `taskID` whenever the
    /// queue or the cached rows they are built from change.
    public func observeTaskCommentConflicts(
        taskID: EntityID, accountID: UUID,
    ) -> AsyncThrowingStream<[TaskCommentConflictReference], Error> {
        notifications.observe()
        let observation = ValueObservation.tracking(
            regions: [Table("mutationQueueItem"), Table("task"), Table("taskComment")],
        ) { db in
            try TaskCommentConflictStore.references(taskID: taskID, accountID: accountID, db: db)
        }
        .removeDuplicates()
        let values = observation.values(in: dbPool)
        return recoveringObservation { continuation in
            for try await references in values {
                continuation.yield(references)
            }
        }
    }

    nonisolated func recoveringObservation<Value: Sendable>(
        consume: @escaping @Sendable (AsyncThrowingStream<Value, Error>.Continuation) async throws -> Void,
    ) -> AsyncThrowingStream<Value, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                while !Task.isCancelled {
                    let generation = self.executionLifecycle?.suspensionGeneration
                    do {
                        try await self.executionLifecycle?.waitUntilResumed()
                        try await consume(continuation)
                        continuation.finish()
                        return
                    } catch {
                        guard !Task.isCancelled else { break }
                        // A suspension can race a fast resume. Recreate the GRDB
                        // iterator even if execution has already resumed.
                        if self.normalizedInterruption(error, since: generation) is CancellationError,
                           self.executionLifecycle != nil {
                            continue
                        }
                        continuation.finish(throwing: error)
                        return
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    #if DEBUG
    public func clearPendingSyncQueue(accountID: UUID) async throws {
        try await write { db in
            _ = try MutationQueueRecord.filter(Column("accountID") == accountID).deleteAll(db)
        }
    }
    #endif

    /// Removes one conflict or unavailable-task recovery for this account.
    public func discardConflictedPendingSyncOperation(id: Int64, accountID: UUID) async throws {
        try await write { db in
            guard let item = try MutationQueueRecord.fetchOne(db, key: id),
                  item.accountID == accountID,
                  item.canDiscardConflict || item.taskUnavailable == true
            else { return }
            if item.operation == .setTaskPosition {
                try KanbanPositionLocalMutations.discard(item, db: db)
            } else if item.isCommentEditConflict {
                try TaskCommentConflictStore.keepServerVersion(item, db: db)
            } else {
                try item.delete(db)
            }
        }
    }

    public func taskConflict(operationID id: Int64, accountID: UUID) async throws -> TaskConflict? {
        try await read { db in
            try TaskConflictReader.conflict(operationID: id, accountID: accountID, db: db)
        }
    }
}

extension LocalStore: PendingSyncOperationsProviding {}

extension LocalStore {
    func observeQuickAddSettings(accountID: UUID) -> AsyncThrowingStream<QuickAddMagicSettings, Error> {
        notifications.observe()
        let values = ValueObservation.tracking { db in
            try QuickAddSettingsRecord.settings(accountID: accountID, db: db)
        }.removeDuplicates().values(in: dbPool)
        return recoveringObservation { continuation in
            for try await value in values {
                continuation.yield(value)
            }
        }
    }
}

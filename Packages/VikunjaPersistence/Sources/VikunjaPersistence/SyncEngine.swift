import Foundation
import GRDB
import os
import VikunjaCore

/// Keeps one account's slice of the local store's cache in step with the
/// server: pulls the server's state in, and drains that account's locally
/// queued mutations back out.
public actor SyncEngine {
    var activeTaskBulkBatches: Set<UUID> = []

    let taskBulkUpdateRepository: TaskBulkUpdateRepositoryProtocol?

    var activeKanbanPositions: Set<Int64> = []

    var activeKanbanMoves: Set<Int64> = []

    var activeKanbanCreations: Set<Int64> = []

    let bucketRepository: BucketRepositoryProtocol?

    let capabilityProvider: CapabilityProvider

    let localStore: LocalStore

    let projectRepository: ProjectRepositoryProtocol

    let labelRepository: LabelRepositoryProtocol

    let taskRepository: TaskRepositoryProtocol

    let relationRepository: TaskRelationRepositoryProtocol

    /// `nil` in tests/constructions that never touch comments. Every real
    /// `SyncEngine` built by the app or `SyncCoordinator` passes one.
    let commentRepository: TaskCommentRepositoryProtocol?

    /// `nil` for engine instances that do not synchronize account preferences.
    let userRepository: UserRepositoryProtocol?

    /// `nil` for engine instances that do not drain saved-filter writes.
    let filterRepository: FilterRepositoryProtocol?

    /// `nil` for engine instances that do not restore from the trash.
    let trashRepository: TrashRepositoryProtocol?

    /// `InstanceAccount.id` — every row this engine reads or writes is
    /// scoped to this one account, since `LocalStore`'s tables hold every
    /// saved account's data together rather than one database file each.
    let accountID: UUID

    let onKanbanCreationRejected: @Sendable (UUID) async -> Void

    public init(
        localStore: LocalStore,
        projectRepository: ProjectRepositoryProtocol,
        labelRepository: LabelRepositoryProtocol,
        taskRepository: TaskRepositoryProtocol,
        relationRepository: TaskRelationRepositoryProtocol,
        taskBulkUpdateRepository: TaskBulkUpdateRepositoryProtocol? = nil,
        commentRepository: TaskCommentRepositoryProtocol? = nil,
        filterRepository: FilterRepositoryProtocol? = nil,
        userRepository: UserRepositoryProtocol? = nil,
        trashRepository: TrashRepositoryProtocol? = nil,
        accountID: UUID,
        bucketRepository: BucketRepositoryProtocol? = nil,
        capabilityProvider: CapabilityProvider = NoopCapabilityProvider(),
        onKanbanCreationRejected: @escaping @Sendable (UUID) async -> Void = { _ in },
    ) {
        self.taskBulkUpdateRepository = taskBulkUpdateRepository
        self.bucketRepository = bucketRepository
        self.capabilityProvider = capabilityProvider
        self.localStore = localStore
        self.projectRepository = projectRepository
        self.labelRepository = labelRepository
        self.taskRepository = taskRepository
        self.relationRepository = relationRepository
        self.commentRepository = commentRepository
        self.filterRepository = filterRepository
        self.userRepository = userRepository
        self.trashRepository = trashRepository
        self.accountID = accountID
        self.onKanbanCreationRejected = onKanbanCreationRejected
    }

    /// Pull before draining to preserve timestamp-based conflict detection.
    /// Each phase is independent: healthy data is committed even if another
    /// request fails. Remaining queue entries make partial uploads observable.
    public func synchronize() async throws {
        let phases: [@Sendable () async throws -> Void] = [
            { try await self.syncQuickAddSettings() },
            { try await self.pullProjects() },
            { try await self.drainProjectMutations() },
            { try await self.drainFilterMutations() },
            { try await self.pullFilterQueries() },
            { try await self.pullLabels() },
            { try await self.drainLabelMutations() },
            { try await self.pullTasks() },
            { try await self.drainTaskMutations() },
            { try await self.drainCommentMutations() },
            { try await self.drainProjectDeletions() },
        ]
        var firstError: (any Error)?
        for phase in phases {
            try Task.checkCancellation()
            do { try await phase() } catch {
                try checkSyncInterruption(error)
                firstError = firstError ?? error
            }
        }
        if let firstError {
            throw firstError
        }
        let remaining = try await localStore.read { db in
            try MutationQueueRecord.filter(Column("accountID") == self.accountID).fetchAll(db)
        }
        guard !remaining.isEmpty else { return }
        if remaining.allSatisfy(\.isBlockedByConflict) {
            throw SyncConflictsPending()
        }
        throw SyncIncompleteError()
    }

    // MARK: - Draining queued mutations

    enum DrainError: Error {
        /// `payload` was nil, or didn't decode as the shape its `operation` expects.
        case invalidPayload
    }

    enum DrainOutcome {
        case pushed
        case deferred
        case conflicted
        case skipped
    }

    /// An edit can coalesce into a queue row while its earlier payload is
    /// awaiting the server. Preserve that newer intent and rebase it on our
    /// own successful response; a completed create becomes an update.
    static func completePush(
        _ sent: MutationQueueRecord, updatedAt: Date?, task: VikunjaTask? = nil,
        projectFields: ProjectEditableFields? = nil, labelFields: LabelEditableFields? = nil,
        commentText: String? = nil, db: Database,
    ) throws {
        guard var current = try MutationQueueRecord.fetchOne(db, key: sent.id),
              current.taskUnavailable != true else { return }
        guard current.payload != sent.payload || current.operation != sent.operation else {
            try current.delete(db)
            return
        }
        if current.operation == .create {
            current.operation = .update
        }
        if current.entityType == .project,
           let sentPayload = try decode(ProjectCreateOrUpdatePayload.self, from: sent.payload),
           let payload = try decode(ProjectCreateOrUpdatePayload.self, from: current.payload),
           let projectFields {
            // Keep only what changed after the upload started, so server values
            // merged by that upload aren't reverted by the newer edit.
            let rebased = projectFields.applyingChanges(
                from: ProjectEditableFields(sentPayload), to: ProjectEditableFields(payload),
            )
            current.payload = try encodePayload(ProjectCreateOrUpdatePayload(
                rebased, baseUpdatedAt: updatedAt, baseFields: projectFields,
            ))
        }
        if current.entityType == .label,
           let sentPayload = try decode(LabelCreateOrUpdatePayload.self, from: sent.payload),
           let payload = try decode(LabelCreateOrUpdatePayload.self, from: current.payload),
           let labelFields {
            let rebased = labelFields.applyingChanges(
                from: LabelEditableFields(sentPayload), to: LabelEditableFields(payload),
            )
            current.payload = try encodePayload(LabelCreateOrUpdatePayload(
                title: rebased.title, hexColor: rebased.hexColor, baseFields: labelFields,
            ))
        }
        if current.entityType == .comment, let commentText,
           var payload = try decode(TaskCommentUpdatePayload.self, from: current.payload) {
            payload.baseText = commentText
            current.payload = try encodePayload(payload)
        }
        if current.entityType == .task,
           var payload = try decode(TaskCreateOrUpdatePayload.self, from: current.payload) {
            payload.baseUpdatedAt = updatedAt
            if let task {
                payload.baseFields = try TaskEditableFields.server(task, accountID: sent.accountID, db: db)
            }
            current.payload = try encodePayload(payload)
        }
        current.needsConflictResolution = false
        current.baseUpdatedAt = updatedAt
        current.status = .pending
        current.lastError = nil
        current.failureDetails = nil
        current.retryCount = 0
        try current.update(db)
    }

    /// A local-only row can be deleted while its create is in flight. Keep a
    /// durable delete for the newly assigned server id, rather than leaving
    /// a remote object the user already removed locally.
    static func enqueueCompensatingDelete(_ sent: MutationQueueRecord, remoteID: Int, db: Database) throws {
        let payload: String
        switch sent.entityType {
        case .project: payload = try encodePayload(ProjectDeletePayload(remoteID: remoteID))
        case .label: payload = try encodePayload(LabelDeletePayload(remoteID: remoteID))
        case .task: payload = try encodePayload(TaskDeletePayload(remoteID: remoteID))
        case .comment:
            guard let created = try decode(TaskCommentCreatePayload.self, from: sent.payload) else { return }
            payload = try encodePayload(TaskCommentDeletePayload(taskLocalID: created.taskLocalID, remoteID: remoteID))
        case .filter, .quickAddSettings: return
        }
        var deletion = MutationQueueRecord(
            id: nil, accountID: sent.accountID, entityType: sent.entityType, operation: .delete,
            targetLocalID: sent.targetLocalID, payload: payload, createdAt: Date(), retryCount: 0,
            lastError: nil, status: .pending, needsConflictResolution: false,
        )
        try deletion.insert(db)
    }

    private static func encodePayload(_ payload: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let encoded = try String(bytes: encoder.encode(payload), encoding: .utf8) else {
            throw DrainError.invalidPayload
        }
        return encoded
    }

    func flagConflict(_ item: MutationQueueRecord) async throws {
        try await localStore.write { db in
            guard var row = try MutationQueueRecord.fetchOne(db, key: item.id),
                  row.taskUnavailable != true, row.payload == item.payload else { return }
            row.needsConflictResolution = true
            try row.update(db)
        }
    }

    /// Flags a task conflict and caches the server task it was detected
    /// against in the same transaction. The server is the source of truth, so
    /// the conflict UI compares the queued edit against this cached row
    /// instead of depending on the follow-up pull succeeding.
    /// `afterPushingFrom` is the task's cached project when this drain already
    /// pushed the edit's non-conflicting fields, so filtered Kanban views of
    /// both projects refresh their membership like after any other push.
    func flagTaskConflict(
        _ item: MutationQueueRecord, server: VikunjaTask, afterPushingFrom pushedProjectLocalID: UUID? = nil,
    ) async throws {
        try await localStore.write { db in
            if let pushedProjectLocalID {
                var projects: Set<UUID> = [pushedProjectLocalID]
                if let destination = try TaskEditableFields.server(server, accountID: item.accountID, db: db) {
                    projects.insert(destination.projectLocalID)
                }
                try KanbanViewRecord.markAutomaticMembershipForRefresh(
                    accountID: item.accountID, projectIDs: projects, db: db,
                )
            }
            guard var row = try MutationQueueRecord.fetchOne(db, key: item.id),
                  row.payload == item.payload else { return }
            row.needsConflictResolution = true
            try row.update(db)
            try Self.cacheConflictingServerTask(server, targetLocalID: item.targetLocalID, db: db)
        }
    }

    /// Writes `task` to its cached row with the same protection rule a pull
    /// uses: another queued edit for the task keeps its local values.
    static func cacheConflictingServerTask(_ task: VikunjaTask, targetLocalID: UUID, db: Database) throws {
        guard let remoteID = task.id.remoteValue,
              let row = try TaskRecord.fetchOne(db, key: targetLocalID) else { return }
        let projects = try ProjectRecord.filter(Column("accountID") == row.accountID).fetchAll(db)
        try upsertTaskRows(
            for: [task], accountID: row.accountID, localIDByRemoteID: [remoteID: targetLocalID],
            projectLocalIDByRemoteID: Dictionary(
                projects.compactMap { project in project.remoteID.map { ($0, project.localID) } },
                uniquingKeysWith: { first, _ in first },
            ),
            protectedLocalIDs: queuedTargetLocalIDs(accountID: row.accountID, entityType: .task, db: db),
            db: db,
        )
    }

    func markFailed(_ item: MutationQueueRecord, error: Error) async throws {
        try checkSyncInterruption(error)
        // Connectivity can disappear after the coordinator's reachability check.
        // Leave pending work pending, preserve earlier failures, and report offline
        // to the refresh caller rather than turning it into SyncIncompleteError.
        guard (error as? VikunjaError) != .offline else { throw error }
        try? await localStore.write { db in
            guard var row = try MutationQueueRecord.fetchOne(db, key: item.id),
                  row.payload == item.payload, row.operation == item.operation else { return }
            row.retryCount += 1
            row.recordFailure(error)
            row.status = .failed
            try row.update(db)
        }
    }

    static func resolveRemoteID(forLocalID localID: UUID?, db: Database) throws -> Int? {
        guard let localID else { return nil }
        return try ProjectRecord.fetchOne(db, key: localID)?.remoteID
    }

    func decodePayload<T: Decodable>(_ payload: String?) throws -> T? {
        try Self.decode(T.self, from: payload)
    }

    static func decode<T: Decodable>(_ type: T.Type, from payload: String?) throws -> T? {
        guard let payload, let data = payload.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }
}

/// Some queued uploads failed or are still waiting to be sent after the refresh.
struct SyncIncompleteError: LocalizedError {
    var errorDescription: String? {
        String(localized: "Some changes could not be synced. Check Pending Sync in Settings.", bundle: .module)
    }
}

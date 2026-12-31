import Foundation
import GRDB
import VikunjaCore

/// Local-first project repository. Reads only query the account's database;
/// writes atomically persist local state and durable intent, then request the
/// shared account scheduler. No repository owns a network engine.
public actor OfflineProjectRepository: ProjectRepositoryProtocol {
    private let localStore: LocalStore
    private let accountID: UUID
    private let syncRequester: SyncRequesting
    private let reachability: (any ReachabilityMonitoring)?

    public init(
        localStore: LocalStore, accountID: UUID, syncRequester: SyncRequesting,
        reachability: (any ReachabilityMonitoring)? = nil,
    ) {
        self.localStore = localStore
        self.accountID = accountID
        self.syncRequester = syncRequester
        self.reachability = reachability
    }

    public func fetchProjects() async throws -> [Project] {
        try await localStore.read { db in
            let rows = try Self.accountRows(self.accountID, db: db)
            let hiddenLocalIDs = try ProjectSubtree.pendingDeleteIDs(accountID: self.accountID, rows: rows, db: db)
            let rowsByLocalID = Dictionary(uniqueKeysWithValues: rows.map { ($0.localID, $0) })
            return rows
                .filter { !hiddenLocalIDs.contains($0.localID) }
                .map { Self.project(from: $0, rowsByLocalID: rowsByLocalID) }
        }
    }

    public func fetchProject(id: EntityID) async throws -> Project {
        try await readProject(id: id)
    }

    private func readProject(id: EntityID) async throws -> Project {
        try await localStore.read { db in
            let rows = try Self.accountRows(self.accountID, db: db)
            guard let row = Self.findRow(matching: id, in: rows) else { throw VikunjaError.notFound }
            let hiddenLocalIDs = try ProjectSubtree.pendingDeleteIDs(accountID: self.accountID, rows: rows, db: db)
            guard !hiddenLocalIDs.contains(row.localID) else { throw VikunjaError.notFound }
            let rowsByLocalID = Dictionary(uniqueKeysWithValues: rows.map { ($0.localID, $0) })
            return Self.project(from: row, rowsByLocalID: rowsByLocalID)
        }
    }

    public func create(_ project: Project) async throws -> Project {
        let localID = UUID()
        let pendingOnlineCreationAt = await reachability?.isReachable == true ? Date() : nil
        try await localStore.write { db in
            let rows = try Self.accountRows(self.accountID, db: db)
            let parentLocalID = project.parentProjectID.flatMap { Self.resolveLocalID(matching: $0, in: rows) }
            try ProjectRecord(
                localID: localID,
                accountID: self.accountID,
                remoteID: nil,
                title: project.title,
                description: project.description,
                isArchived: project.isArchived,
                isFavorite: project.isFavorite,
                parentProjectLocalID: parentLocalID,
                position: project.position,
                hexColor: project.hexColor,
                serverUpdatedAt: nil,
                pendingOnlineCreationAt: pendingOnlineCreationAt,
            ).insert(db)
            let payload = ProjectCreateOrUpdatePayload(
                title: project.title,
                description: project.description,
                isArchived: project.isArchived,
                isFavorite: project.isFavorite,
                parentProjectLocalID: parentLocalID,
                position: project.position,
                hexColor: project.hexColor,
                baseUpdatedAt: nil,
            )
            try Self.enqueueOrCoalesce(context: EnqueueContext(
                operation: .create,
                targetLocalID: localID,
                accountID: self.accountID,
                payload: payload,
                baseUpdatedAt: nil,
            ), db: db)
        }
        await triggerDrainIfOnline()
        return try await readProject(id: .local(localID))
    }

    public func update(_ project: Project) async throws -> Project {
        try await updateProject(id: project.id) { $0 = project }
    }

    public func editProject(
        id: EntityID, title: String, hexColor: String, parentProjectID: EntityID?,
    ) async throws -> Project {
        try await updateProject(id: id) { project in
            project.title = title
            project.hexColor = hexColor
            project.parentProjectID = parentProjectID
        }
    }

    private func updateProject(
        id: EntityID, change: @Sendable (inout Project) -> Void,
    ) async throws -> Project {
        try await localStore.write { db in
            let rows = try Self.accountRows(self.accountID, db: db)
            guard var row = Self.findRow(matching: id, in: rows) else { throw VikunjaError.notFound }
            let rowsByLocalID = Dictionary(uniqueKeysWithValues: rows.map { ($0.localID, $0) })
            var project = Self.project(from: row, rowsByLocalID: rowsByLocalID)
            change(&project)
            let baseline = try Self.editBaseline(for: row, db: db)
            let parentLocalID = project.parentProjectID.flatMap { Self.resolveLocalID(matching: $0, in: rows) }
            let fields = ProjectEditableFields(project, parentProjectLocalID: parentLocalID)
            row.apply(fields)
            try row.save(db)

            let payload = ProjectCreateOrUpdatePayload(
                fields, baseUpdatedAt: baseline.updatedAt, baseFields: baseline.fields,
            )
            // A row that's never synced still has its original `create`
            // pending - that's the mutation this edit must update in place,
            // since `drainUpdate` bails out on a row with no `remoteID` yet.
            let operation: MutationOperation = row.remoteID == nil ? .create : .update
            try Self.enqueueOrCoalesce(context: EnqueueContext(
                operation: operation,
                targetLocalID: row.localID,
                accountID: self.accountID,
                payload: payload,
                baseUpdatedAt: baseline.updatedAt,
            ), db: db)
        }
        await triggerDrainIfOnline()
        return try await readProject(id: id)
    }

    /// The server state an edit is relative to. An edit still queued keeps its
    /// original baseline: the cached row already holds local values, and a
    /// pull may have moved its timestamp since. A flagged conflict doesn't
    /// count, because its row was reset to the server's version.
    private static func editBaseline(
        for row: ProjectRecord, db: Database,
    ) throws -> (fields: ProjectEditableFields?, updatedAt: Date?) {
        let queued = try MutationQueueRecord.fetchAll(db).first {
            $0.accountID == row.accountID && $0.entityType == .project && $0.targetLocalID == row.localID
                && ($0.operation == .create || $0.operation == .update) && !$0.needsConflictResolution
        }
        if let queued, let payload = try SyncEngine.decode(ProjectCreateOrUpdatePayload.self, from: queued.payload) {
            return (payload.baseFields, payload.baseUpdatedAt)
        }
        return (row.remoteID == nil ? nil : ProjectEditableFields(row), row.serverUpdatedAt)
    }

    public func delete(id: EntityID) async throws {
        try await localStore.write { db in
            _ = try Self.queueDeletion(id: id, accountID: self.accountID, db: db)
        }
        await triggerDrainIfOnline()
    }

    /// Hides the project's whole subtree and queues its deletion. Work already
    /// queued inside it stays behind the deletion, so undoing it brings back
    /// everything as it was. Returns the project's server ID, or `nil` when it
    /// was never uploaded and is gone for good.
    static func queueDeletion(id: EntityID, accountID: UUID, db: Database) throws -> Int? {
        let rows = try accountRows(accountID, db: db)
        guard let row = findRow(matching: id, in: rows) else { throw VikunjaError.notFound }
        if let remoteID = row.remoteID {
            try TrashQueue.queueDeletion(
                entityType: .project, localID: row.localID, remoteID: remoteID, accountID: accountID, db: db,
            )
            return remoteID
        }

        let subtreeIDs = ProjectSubtree.localIDs(rootIDs: [row.localID], rows: rows)
        try ProjectSubtree.discardMutations(projectIDs: subtreeIDs, accountID: accountID, db: db)
        let remoteRoots = ProjectSubtree.remoteRoots(rootID: row.localID, rows: rows)
        let retainedIDs = ProjectSubtree.localIDs(rootIDs: Set(remoteRoots.map(\.localID)), rows: rows)
        for deletedRow in rows where subtreeIDs.contains(deletedRow.localID)
            && !retainedIDs.contains(deletedRow.localID) {
            try deletedRow.delete(db)
        }
        for root in remoteRoots {
            guard let remoteID = root.remoteID else { continue }
            try TrashQueue.queueDeletion(
                entityType: .project, localID: root.localID, remoteID: remoteID, accountID: accountID, db: db,
            )
        }
        return nil
    }

    private func triggerDrainIfOnline() async {
        await syncRequester.requestSync()
    }

    private static func accountRows(_ accountID: UUID, db: Database) throws -> [ProjectRecord] {
        try ProjectRecord.fetchAll(db).filter { $0.accountID == accountID }
    }

    private static func findRow(matching id: EntityID, in rows: [ProjectRecord]) -> ProjectRecord? {
        switch id {
        case let .local(localID): rows.first { $0.localID == localID }
        case let .remote(remoteID): rows.first { $0.remoteID == remoteID }
        }
    }

    private static func resolveLocalID(matching id: EntityID, in rows: [ProjectRecord]) -> UUID? {
        switch id {
        case let .local(localID): localID
        case let .remote(remoteID): rows.first { $0.remoteID == remoteID }?.localID
        }
    }

    private static func project(from row: ProjectRecord, rowsByLocalID: [UUID: ProjectRecord]) -> Project {
        let parentID = row.parentProjectLocalID.flatMap { rowsByLocalID[$0] }
            .map { $0.remoteID.map(EntityID.remote) ?? .local($0.localID) }
        return Project(
            id: row.remoteID.map(EntityID.remote) ?? .local(row.localID),
            title: row.title,
            description: row.description,
            isArchived: row.isArchived,
            isFavorite: row.isFavorite,
            parentProjectID: parentID,
            position: row.position,
            hexColor: row.hexColor,
            updated: row.serverUpdatedAt,
            localID: row.localID,
            pendingOnlineCreationAt: row.pendingOnlineCreationAt,
        )
    }

    /**
     Replaces an existing pending (or failed and still retryable) mutation
     of the same `operation` against `targetLocalID` in place (preserving
     its original `createdAt`, so several quick edits still drain in their
     original queue position) rather than stacking up one queue row per
     edit. Resets a coalesced-into `.failed` item back to `.pending` —
     this is a fresh edit with its own fresh payload, not a retry of the
     one that failed.
     */
    private struct EnqueueContext {
        let operation: MutationOperation
        let targetLocalID: UUID
        let accountID: UUID
        let payload: any Encodable
        let baseUpdatedAt: Date?
    }

    private static func enqueueOrCoalesce(context: EnqueueContext, db: Database) throws {
        let encoded = try Self.encode(context.payload)
        let existing = try MutationQueueRecord.fetchAll(db).first {
            $0.accountID == context.accountID && $0.entityType == .project && $0.targetLocalID == context.targetLocalID
                && ($0.status == .pending || $0.status == .failed) && $0.operation == context.operation
        }
        if var existing {
            existing.payload = encoded
            existing.status = .pending
            existing.needsConflictResolution = false
            existing.lastError = nil
            existing.failureDetails = nil
            existing.retryCount = 0
            existing.baseUpdatedAt = context.baseUpdatedAt
            try existing.update(db)
        } else {
            var item = MutationQueueRecord(
                id: nil,
                accountID: context.accountID,
                entityType: .project,
                operation: context.operation,
                targetLocalID: context.targetLocalID,
                payload: encoded,
                createdAt: Date(),
                retryCount: 0,
                lastError: nil,
                status: .pending,
                needsConflictResolution: false,
                baseUpdatedAt: context.baseUpdatedAt,
            )
            try item.insert(db)
        }
    }

    private static func encode(_ payload: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(payload)
        return String(data: data, encoding: .utf8) ?? ""
    }
}

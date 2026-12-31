import Foundation
import GRDB
import VikunjaCore

extension SyncEngine {
    /// Fetches every project from the server and reconciles it into the
    /// local store: upserts each one by its remote id, deletes a local row
    /// whose remote id is no longer present in the server's response
    /// (unless a mutation is still queued against it — that row might be a
    /// local edit the pull hasn't confirmed yet, not a real server-side
    /// deletion), and records this as the most recent full pull.
    ///
    /// Always a full reconciliation, never a partial one: the server has no
    /// way to filter the project list by `updated`, so there's no cheaper
    /// incremental fetch to fall back to between full pulls the way there
    /// will be for an entity whose list endpoint does support that.
    public func pullProjects() async throws {
        let pulled = try await projectRepository.fetchProjects()
        let now = Date()

        try await localStore.write { db in
            let deletedIDs = try Self.pendingDeleteRemoteIDs(accountID: self.accountID, entityType: .project, db: db)
            let localRows = try ProjectRecord.fetchAll(db).filter { $0.accountID == self.accountID }
            let deletedLocalIDs = try ProjectSubtree.pendingDeleteIDs(
                accountID: self.accountID, rows: localRows, db: db,
            )
            let deletedSubtreeRemoteIDs = Set(localRows.filter { deletedLocalIDs.contains($0.localID) }
                .compactMap(\.remoteID)).union(deletedIDs)
            let remoteProjects = pulled.filter { !deletedSubtreeRemoteIDs.contains($0.id.remoteValue ?? 0) }
            let localIDByRemoteID = Self.reserveLocalIDs(for: remoteProjects, existing: localRows)
            let queuedTargetLocalIDs = try Self.queuedTargetLocalIDs(
                accountID: self.accountID, entityType: .project, db: db,
            ).union(Self.queuedTargetLocalIDs(accountID: self.accountID, entityType: .filter, db: db))
                .union(deletedLocalIDs)
                // The server doesn't list a project until its restore arrives.
                .union(TrashHolds(accountID: self.accountID, db: db).projectIDs)

            try Self.upsertRows(
                for: remoteProjects, accountID: self.accountID, localIDByRemoteID: localIDByRemoteID,
                protectedLocalIDs: queuedTargetLocalIDs, db: db,
            )
            try Self.resolveParentLinks(
                for: remoteProjects, localIDByRemoteID: localIDByRemoteID,
                protectedLocalIDs: queuedTargetLocalIDs, db: db,
            )
            try Self.ensureSavedFilterRows(
                for: remoteProjects, accountID: self.accountID, localIDByRemoteID: localIDByRemoteID, db: db,
            )
            try Self.deleteMissingRows(
                localRows,
                stillPresentRemoteIDs: Set(remoteProjects.compactMap(\.id.remoteValue)),
                protectedLocalIDs: queuedTargetLocalIDs,
                db: db,
            )

            try SyncStateRecord(accountID: self.accountID, entityType: .project, lastPulledAt: now).save(db)
        }
    }

    /// A localID for every remote project: an existing row's own, or a
    /// fresh `UUID` for one not seen before. Resolved up front so a child's
    /// parent link can be looked up below regardless of array order.
    /// `existing` is already scoped to this engine's account, so `remoteID`
    /// only needs to be unique within it, not across every saved account.
    private static func reserveLocalIDs(
        for remoteProjects: [Project],
        existing localRows: [ProjectRecord],
    ) -> [Int: UUID] {
        var localIDByRemoteID: [Int: UUID] = Dictionary(
            uniqueKeysWithValues: localRows.compactMap { row in row.remoteID.map { ($0, row.localID) } },
        )
        for project in remoteProjects {
            guard let remoteID = project.id.remoteValue, localIDByRemoteID[remoteID] == nil else { continue }
            localIDByRemoteID[remoteID] = UUID()
        }
        return localIDByRemoteID
    }

    /// The saved-filter table is a query cache keyed by the pseudo-project's
    /// local id. `/projects` can introduce new filters after the migration's
    /// one-time backfill, so every project pull ensures their cache rows exist.
    private static func ensureSavedFilterRows(
        for remoteProjects: [Project],
        accountID: UUID,
        localIDByRemoteID: [Int: UUID],
        db: Database,
    ) throws {
        for project in remoteProjects {
            guard let remoteID = project.savedFilterID,
                  let pseudoProjectID = project.id.remoteValue,
                  let localID = localIDByRemoteID[pseudoProjectID],
                  try SavedFilterRecord.fetch(projectLocalID: localID, db: db) == nil
            else { continue }
            try SavedFilterRecord(
                projectLocalID: localID,
                accountID: accountID,
                remoteID: remoteID,
                query: "",
                lastPulledAt: nil,
            ).insert(db)
        }
    }

    /// Inserts or updates every remote project, with no parent link yet: a
    /// child can appear before its parent in `remoteProjects`, and
    /// `parentProjectLocalID`'s foreign key would reject pointing at a row
    /// that doesn't exist in the table yet.
    ///
    /// A row in `protectedLocalIDs` keeps its own content (title,
    /// description, ...) instead of taking the server's still-stale
    /// response - a mutation queued against it means there's a local edit
    /// the server doesn't reflect yet, and overwriting that content would
    /// silently discard the edit until the next pull after the queue
    /// finally drains. Its `serverUpdatedAt` is still refreshed, though:
    /// `drainUpdate` compares it against the baseline of edits queued before
    /// field merging, which carry no `baseFields`.
    private static func upsertRows(
        for remoteProjects: [Project],
        accountID: UUID,
        localIDByRemoteID: [Int: UUID],
        protectedLocalIDs: Set<UUID>,
        db: Database,
    ) throws {
        for project in remoteProjects {
            guard let remoteID = project.id.remoteValue, let localID = localIDByRemoteID[remoteID] else { continue }
            if protectedLocalIDs.contains(localID) {
                guard var existing = try ProjectRecord.fetchOne(db, key: localID) else { continue }
                existing.serverUpdatedAt = project.updated
                try existing.save(db)
                continue
            }
            let row = ProjectRecord(
                localID: localID,
                accountID: accountID,
                remoteID: remoteID,
                title: project.title,
                description: project.description,
                isArchived: project.isArchived,
                isFavorite: project.isFavorite,
                parentProjectLocalID: nil,
                position: project.position,
                hexColor: project.hexColor,
                serverUpdatedAt: project.updated,
            )
            try row.save(db)
        }
    }

    /// Every row from `upsertRows` already exists by now, so setting a
    /// non-nil parent link in this second pass can't hit the foreign-key
    /// ordering problem that method avoids. Same `protectedLocalIDs` skip as
    /// `upsertRows` - a row with its own local edit queued (which could be a
    /// re-parent) shouldn't have its parent link silently overwritten either.
    private static func resolveParentLinks(
        for remoteProjects: [Project],
        localIDByRemoteID: [Int: UUID],
        protectedLocalIDs: Set<UUID>,
        db: Database,
    ) throws {
        for project in remoteProjects {
            guard let remoteID = project.id.remoteValue, let localID = localIDByRemoteID[remoteID] else { continue }
            guard !protectedLocalIDs.contains(localID) else { continue }
            guard let parentLocalID = project.parentProjectID?.remoteValue.flatMap({ localIDByRemoteID[$0] }) else {
                continue
            }
            guard var row = try ProjectRecord.fetchOne(db, key: localID) else { continue }
            row.parentProjectLocalID = parentLocalID
            try row.save(db)
        }
    }

    /// Target ids with a mutation still queued against them (pending,
    /// in-flight, or failed-but-retryable) — shared by `upsertRows`,
    /// `resolveParentLinks`, and `deleteMissingRows` to decide what a pull
    /// must leave untouched, since any of those rows holds a local edit the
    /// server doesn't reflect back yet.
    ///
    /// Excludes a conflicted item on purpose: once `drainUpdate` has flagged
    /// one, it can never drain again without a conflict-resolution UI this
    /// app doesn't have yet, so protecting its row forever would leave the
    /// local cache permanently stuck showing the discarded local edit
    /// instead of the server's real state - worse than just letting the
    /// next pull resync it to the truth. The queue item itself still sticks
    /// around with `needsConflictResolution` set, in case a future UI wants
    /// to read it back.
    static func pendingDeleteRemoteIDs(
        accountID: UUID, entityType: MutationEntityType, db: Database,
    ) throws -> Set<Int> {
        let items = try MutationQueueRecord.fetchAll(db).filter {
            $0.accountID == accountID && $0.entityType == entityType && $0.operation == .delete
        }
        return try Set(items.compactMap { item in
            switch entityType {
            case .quickAddSettings: nil
            case .project: try decode(ProjectDeletePayload.self, from: item.payload)?.remoteID
            case .task: try decode(TaskDeletePayload.self, from: item.payload)?.remoteID
            case .label: try decode(LabelDeletePayload.self, from: item.payload)?.remoteID
            case .comment: try decode(TaskCommentDeletePayload.self, from: item.payload)?.remoteID
            case .filter: try decode(FilterDeletePayload.self, from: item.payload)?.remoteID
            }
        })
    }

    static func queuedTargetLocalIDs(
        accountID: UUID,
        entityType: MutationEntityType,
        db: Database,
    ) throws -> Set<UUID> {
        try Set(
            MutationQueueRecord.fetchAll(db)
                .filter {
                    $0.accountID == accountID && $0.entityType == entityType
                        && (!$0.needsConflictResolution || [.moveBucket, .setTaskPosition].contains($0.operation))
                        && ($0.status == .pending || $0.status == .inFlight || $0.status == .failed)
                }
                .map(\.targetLocalID),
        )
    }

    /// Drops a local row whose remote id is no longer in the server's
    /// response, unless a mutation is still queued against it — that row
    /// might be a local edit the pull hasn't confirmed yet, not a real
    /// server-side deletion. `localRows` is already scoped to `accountID`.
    private static func deleteMissingRows(
        _ localRows: [ProjectRecord],
        stillPresentRemoteIDs: Set<Int>,
        protectedLocalIDs: Set<UUID>,
        db: Database,
    ) throws {
        for row in localRows {
            guard let remoteID = row.remoteID, !stillPresentRemoteIDs.contains(remoteID) else { continue }
            guard !protectedLocalIDs.contains(row.localID) else { continue }
            try row.delete(db)
        }
    }

    /// Replays every queued, non-conflicted project mutation against the
    /// server, oldest first. A `create`/`update` whose payload references a
    /// parent project that hasn't itself synced yet (no remote id) is left
    /// in the queue for a later drain pass — by processing in the order
    /// mutations were queued, a parent's own `create` (necessarily queued
    /// before any child that references it) has already run earlier in
    /// this same pass if it's going to succeed at all, so this only
    /// actually defers anything when the parent's own create is still
    /// failing. One item's rejection doesn't stop the rest from draining;
    /// an offline response suspends the phase without failing queued work.
    ///
    /// Includes `.failed` items alongside `.pending` ones — a drain that
    /// failed once (a dead token, a momentary 500, ...) still deserves
    /// another shot on the very next trigger, rather than being stuck
    /// invisibly forever just because one earlier attempt didn't work.
    /// `status`/`retryCount`/`lastError` stay around as diagnostics, not as
    /// a terminal "never again" state.
    ///
    /// Re-pulls once more at the end if this pass flagged a new conflict —
    /// that conflicted row no longer protects its own content against a
    /// pull (see `queuedTargetLocalIDs`), so this is what actually resyncs
    /// it to the server's real state in the same pass that discovered the
    /// conflict, rather than leaving the discarded local edit on screen
    /// until whatever the next unrelated sync trigger happens to be.
    ///
    /// When the server has a trash, deletions wait for
    /// `drainProjectDeletions()` instead.
    public func drainProjectMutations() async throws {
        let queued = try await queuedProjectMutations()
        guard !queued.isEmpty else { return }
        let uploadsBeforeDeleting = await uploadsWorkBeforeDeleting()
        let items = queued.filter { !uploadsBeforeDeleting || $0.operation != .delete }
        var needsPull = false
        var restored = false
        for item in items {
            try Task.checkCancellation()
            guard try await !isHeldByTrash(item, uploadsBeforeDeleting: uploadsBeforeDeleting) else { continue }
            // Evaluate each drain before checking its outcome; a `where` filter
            // would skip the work that determines whether there is a conflict.
            let outcome = try await drain(item)
            restored = restored || (item.operation == .restore && outcome == .pushed)
            needsPull = needsPull || outcome == .conflicted
        }
        if restored {
            // Brings back the restored projects and their sub-projects before
            // tasks are pulled.
            try await pullProjects()
        } else if needsPull {
            try? await pullProjects()
        }
    }

    /// Deletes projects once everything queued inside them had its chance to
    /// upload, so the server's trash keeps that work too. Without a trash,
    /// `drainProjectMutations()` already handled them.
    func drainProjectDeletions() async throws {
        let items = try await queuedProjectMutations().filter { $0.operation == .delete }
        guard !items.isEmpty, await uploadsWorkBeforeDeleting() else { return }
        for item in items {
            try Task.checkCancellation()
            guard try await !isHeldByTrash(item, uploadsBeforeDeleting: true) else { continue }
            _ = try await drain(item)
        }
    }

    private func queuedProjectMutations() async throws -> [MutationQueueRecord] {
        try await localStore.read { db in
            try MutationQueueRecord.fetchAll(db)
                .filter {
                    $0.accountID == self.accountID && $0.entityType == .project
                        && ($0.status == .pending || $0.status == .failed) && !$0.needsConflictResolution
                }
                .sorted { ($0.trashDrainOrder, $0.createdAt) < ($1.trashDrainOrder, $1.createdAt) }
        }
    }

    private func drain(_ queued: MutationQueueRecord) async throws -> DrainOutcome {
        var item = queued
        if item.operation == .delete {
            guard let claimed = try await claimDeletion(item) else { return .skipped }
            item = claimed
        }
        do {
            switch item.operation {
            case .create: return try await drainCreate(item)
            case .update: return try await drainUpdate(item)
            case .delete: return try await drainDelete(item)
            case .restore: return try await drainProjectRestore(item)
            case .addLabel, .removeLabel, .addRelation, .removeRelation, .moveBucket, .setTaskPosition,
                 .setCompletion, .setDueDate:
                // Only ever queued against `entityType: .task` - unreachable
                // here since `drainProjectMutations()` filters to `.project`.
                return .skipped
            }
        } catch {
            try await markFailed(item, error: error)
            return .skipped
        }
    }

    private func drainCreate(_ item: MutationQueueRecord) async throws -> DrainOutcome {
        guard let payload: ProjectCreateOrUpdatePayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        let resolvedParentID = try await localStore.read { db in
            try Self.resolveRemoteID(forLocalID: payload.parentProjectLocalID, db: db)
        }
        guard payload.parentProjectLocalID == nil || resolvedParentID != nil else {
            return .deferred // The parent hasn't synced yet — retry this item on a later pass.
        }
        let fields = ProjectEditableFields(payload)
        let created = try await projectRepository.create(
            fields.project(id: .local(item.targetLocalID), parentProjectID: resolvedParentID.map(EntityID.remote)),
        )
        try await applyProjectPushResult(created, pushed: fields, sent: fields, completing: item)
        return .pushed
    }

    private func drainUpdate(_ item: MutationQueueRecord) async throws -> DrainOutcome {
        guard let payload: ProjectCreateOrUpdatePayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        let (currentRow, resolvedParentID) = try await localStore.read { db in
            let row = try ProjectRecord.fetchOne(db, key: item.targetLocalID)
            let parentID = try Self.resolveRemoteID(forLocalID: payload.parentProjectLocalID, db: db)
            return (row, parentID)
        }
        guard let currentRow, let remoteID = currentRow.remoteID else {
            return .skipped // Not synced yet — there's nothing server-side to update.
        }
        if let baseFields = payload.baseFields {
            return try await drainMergedUpdate(item, payload: payload, baseFields: baseFields, remoteID: remoteID)
        }
        guard payload.parentProjectLocalID == nil || resolvedParentID != nil else {
            return .deferred // The new parent hasn't synced yet — retry this item on a later pass.
        }
        if let baseUpdatedAt = payload.baseUpdatedAt, let serverUpdatedAt = currentRow.serverUpdatedAt,
           serverUpdatedAt.timeIntervalSince(baseUpdatedAt) > 1 {
            try await flagConflict(item)
            return .conflicted
        }
        let fields = ProjectEditableFields(payload)
        let updated = try await projectRepository.update(
            fields.project(id: .remote(remoteID), parentProjectID: resolvedParentID.map(EntityID.remote)),
        )
        try await applyProjectPushResult(updated, pushed: fields, sent: fields, completing: item)
        return .pushed
    }

    /// Applies only the fields the person changed on top of the server's
    /// current project. Fetches it first because the update endpoint replaces
    /// the whole object, and the pull doesn't cache content for a project
    /// with queued work.
    private func drainMergedUpdate(
        _ item: MutationQueueRecord, payload: ProjectCreateOrUpdatePayload,
        baseFields: ProjectEditableFields, remoteID: Int,
    ) async throws -> DrainOutcome {
        let edited = ProjectEditableFields(payload)
        var parentRemoteID: Int?
        let changesParent = edited.parentProjectLocalID != baseFields.parentProjectLocalID
        if changesParent {
            parentRemoteID = try await localStore.read { db in
                try Self.resolveRemoteID(forLocalID: edited.parentProjectLocalID, db: db)
            }
            guard edited.parentProjectLocalID == nil || parentRemoteID != nil else {
                return .deferred // The new parent hasn't synced yet — retry this item on a later pass.
            }
        }

        let server = try await projectRepository.fetchProject(id: .remote(remoteID))
        let serverParentLocalID = try await localStore.read { db in
            try ProjectRecord.fetchAll(db).first {
                $0.accountID == self.accountID && $0.remoteID != nil
                    && $0.remoteID == server.parentProjectID?.remoteValue
            }?.localID
        }
        let serverFields = ProjectEditableFields(server, parentProjectLocalID: serverParentLocalID)
        let merged = serverFields.applyingChanges(from: baseFields, to: edited)
        guard merged != serverFields else {
            // The server already holds this result, so there's nothing to upload.
            try await applyProjectPushResult(server, pushed: merged, sent: edited, completing: item)
            return .pushed
        }
        // An untouched parent keeps the server's id even when it isn't cached here.
        let parentID = changesParent ? parentRemoteID.map(EntityID.remote) : server.parentProjectID
        let updated = try await projectRepository.update(
            merged.project(id: .remote(remoteID), parentProjectID: parentID),
        )
        try await applyProjectPushResult(updated, pushed: merged, sent: edited, completing: item)
        return .pushed
    }

    private func drainDelete(_ item: MutationQueueRecord) async throws -> DrainOutcome {
        guard let payload: ProjectDeletePayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        do {
            try await projectRepository.delete(id: .remote(payload.remoteID))
        } catch VikunjaError.notFound {
            // An earlier attempt may have reached the server before losing
            // its response. Already absent is a successful delete too.
        }
        try await localStore.write { db in
            // Undone while the request was in flight: the queued restore needs
            // the local copy.
            guard try TrashQueue.isCurrent(item, db: db) else { return }
            try ProjectSubtree.remove(rootID: item.targetLocalID, accountID: self.accountID, db: db)
            try item.delete(db)
        }
        return .pushed
    }

    /// Persists a successful `create`/`update`'s server response and
    /// removes the drained queue item. Shared because the two operations'
    /// post-success bookkeeping is otherwise identical — `create` is simply
    /// the case where `remoteID` was `nil` beforehand.
    ///
    /// `sent` is the local state the upload started from and `pushed` what the
    /// server now holds. A field edited again during the request differs from
    /// `sent` and keeps its newer local value.
    private func applyProjectPushResult(
        _ project: Project, pushed: ProjectEditableFields, sent: ProjectEditableFields,
        completing item: MutationQueueRecord,
    ) async throws {
        guard let remoteID = project.id.remoteValue else {
            preconditionFailure("SyncEngine: a pushed create/update's response must carry a resolved remote id")
        }
        // The server can assign its own position.
        var confirmed = pushed
        confirmed.position = project.position
        let confirmedFields = confirmed
        try await localStore.write { db in
            if var row = try ProjectRecord.fetchOne(db, key: item.targetLocalID) {
                row.remoteID = remoteID
                row.serverUpdatedAt = project.updated
                row.pendingOnlineCreationAt = nil
                row.apply(confirmedFields.applyingChanges(from: sent, to: ProjectEditableFields(row)))
                try row.save(db)
            } else if item.operation == .create {
                try Self.enqueueCompensatingDelete(item, remoteID: remoteID, db: db)
            }
            try Self.completePush(item, updatedAt: project.updated, projectFields: confirmedFields, db: db)
        }
    }
}

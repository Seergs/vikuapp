import Foundation
import GRDB
import os
import VikunjaCore

private let syncLogger = Logger(subsystem: "dev.sergiosuarez.vikunja", category: "sync")

extension SyncEngine {
    // MARK: - Pulling tasks

    private struct VirtualTaskSnapshot {
        let projectLocalID: UUID
        let tasks: [VikunjaTask]
    }

    private struct TaskPullResult {
        let tasks: [VikunjaTask]
        let fetchedProjectLocalIDs: Set<UUID>
        let virtualSnapshots: [VirtualTaskSnapshot]
        let firstError: (any Error)?
    }

    /// Fetches tasks for real and virtual projects after the project pull.
    /// Real projects own task records; negative-id virtual projects add
    /// membership snapshots without changing a task's owning project.
    /// Each snapshot is replaced only after its own fetch succeeds, so a
    /// partial network failure never wipes the last usable offline copy.
    public func pullTasks() async throws {
        let now = Date()
        let projectRows = try await localStore.read { db in
            try ProjectRecord.fetchAll(db).filter { $0.accountID == self.accountID }
        }
        let attachmentRevisions = try await attachmentCatalogRevisions()
        let result = try await fetchTaskPullResult(projectRows: projectRows)
        let unavailable = try await confirmUnavailableTasks(in: result)
        try await applyTaskPullResult(
            result, projectRows: projectRows, pulledAt: now, unavailable: unavailable,
            attachmentRevisions: attachmentRevisions,
        )
        if let firstError = result.firstError {
            throw firstError
        }
    }

    private func fetchTaskPullResult(projectRows: [ProjectRecord]) async throws -> TaskPullResult {
        var remoteTasks: [VikunjaTask] = []
        var fetchedProjectLocalIDs: Set<UUID> = []
        var virtualSnapshots: [VirtualTaskSnapshot] = []
        var firstError: (any Error)?
        // A project in the trash answers as missing. Its tasks stay cached
        // until its deletion or restore settles.
        let heldProjects = try await localStore.read { db in
            try TrashHolds(accountID: self.accountID, db: db).projectIDs
        }
        for projectRow in projectRows where !heldProjects.contains(projectRow.localID) {
            guard let remoteProjectID = projectRow.remoteID else { continue }
            do {
                let tasks = try await taskRepository.fetchTasks(projectID: .remote(remoteProjectID))
                remoteTasks += tasks
                if remoteProjectID < 0 {
                    virtualSnapshots.append(VirtualTaskSnapshot(projectLocalID: projectRow.localID, tasks: tasks))
                } else if remoteProjectID > 0 {
                    fetchedProjectLocalIDs.insert(projectRow.localID)
                }
            } catch {
                try checkSyncInterruption(error)
                firstError = firstError ?? error
            }
        }

        var tasksByRemoteID: [Int: VikunjaTask] = [:]
        for task in remoteTasks {
            guard let remoteID = task.id.remoteValue else { continue }
            tasksByRemoteID[remoteID] = task
        }
        let projectLocalIDByRemoteID = Dictionary(
            uniqueKeysWithValues: projectRows.compactMap { row in row.remoteID.map { ($0, row.localID) } },
        )
        for snapshot in virtualSnapshots {
            let unresolvedCount = snapshot.tasks.filter { task in
                guard let remoteID = task.projectID.remoteValue else { return true }
                return projectLocalIDByRemoteID[remoteID] == nil
            }.count
            if unresolvedCount > 0 {
                syncLogger.warning(
                    "Skipping \(unresolvedCount, privacy: .public) virtual task memberships with uncached projects.",
                )
            }
        }
        return TaskPullResult(
            tasks: Array(tasksByRemoteID.values),
            fetchedProjectLocalIDs: fetchedProjectLocalIDs,
            virtualSnapshots: virtualSnapshots,
            firstError: firstError,
        )
    }

    private func confirmUnavailableTasks(in result: TaskPullResult) async throws -> Set<Int> {
        let present = Set(result.tasks.compactMap(\.id.remoteValue))
        let candidates = try await localStore.read { db in
            let pending = try UnavailableTaskRecovery.pendingItems(accountID: self.accountID, db: db)
            let heldProjects = try TrashHolds(accountID: self.accountID, db: db).projectIDs
            return try TaskRecord.filter(Column("accountID") == self.accountID).fetchAll(db)
                .compactMap { row in
                    // Missing is expected for a task waiting to leave the trash.
                    guard let remoteID = row.remoteID, !present.contains(remoteID),
                          !heldProjects.contains(row.projectLocalID),
                          let items = pending[row.localID],
                          !items.contains(where: { $0.operation == .restore }) else { return nil as Int? }
                    return remoteID
                }
        }
        var unavailable = Set<Int>()
        for id in candidates {
            try Task.checkCancellation()
            do {
                _ = try await taskRepository.fetchTask(id: .remote(id))
            } catch VikunjaError.notFound {
                unavailable.insert(id)
            } catch {
                try checkSyncInterruption(error)
            }
        }
        return unavailable
    }

    /// Fetches the task itself so a 404 from another resource cannot retire an edit.
    func fetchTaskForEdit(localID: UUID, remoteID: Int) async throws -> VikunjaTask? {
        do {
            return try await taskRepository.fetchTask(id: .remote(remoteID))
        } catch VikunjaError.notFound {
            try await retainUnavailableTask(localID: localID, remoteID: remoteID)
            return nil
        }
    }

    func retainUnavailableTask(localID: UUID, remoteID: Int) async throws {
        try await localStore.write { db in
            guard let row = try TaskRecord.fetchOne(db, key: localID),
                  row.accountID == self.accountID, row.remoteID == remoteID else { return }
            let pending = try UnavailableTaskRecovery.pendingItems(accountID: self.accountID, db: db)
            try Self.removeUnavailableTask(row, items: pending[localID] ?? [], db: db)
        }
    }

    private static func removeUnavailableTask(
        _ row: TaskRecord, items: [MutationQueueRecord], db: Database,
    ) throws {
        if items.contains(where: { $0.entityType == .task && $0.operation == .delete }) {
            for item in items {
                try item.delete(db)
            }
        } else {
            try UnavailableTaskRecovery.retain(items, taskLocalID: row.localID, title: row.title, db: db)
        }
        try TaskRelationDeletion.removeReferences(to: row, db: db)
        try KanbanViewRecord.markAutomaticMembershipForRefresh(
            accountID: row.accountID, projectIDs: [row.projectLocalID], db: db,
        )
        try row.delete(db)
    }

    private func applyTaskPullResult(
        _ result: TaskPullResult,
        projectRows: [ProjectRecord],
        pulledAt: Date,
        unavailable: Set<Int>,
        attachmentRevisions: [UUID: UUID],
    ) async throws {
        let projectLocalIDByRemoteID = Dictionary(
            uniqueKeysWithValues: projectRows.compactMap { row in row.remoteID.map { ($0, row.localID) } },
        )
        let stillPresentRemoteIDs = Set(result.tasks.compactMap(\.id.remoteValue))
        try await localStore.write { db in
            let deletedIDs = try Self.pendingDeleteRemoteIDs(accountID: self.accountID, entityType: .task, db: db)
            let remoteTasks = result.tasks.filter { !deletedIDs.contains($0.id.remoteValue ?? 0) }
            let pending = try UnavailableTaskRecovery.pendingItems(accountID: self.accountID, db: db)
            let rows = try TaskRecord.filter(Column("accountID") == self.accountID).fetchAll(db)
            let localRows = try rows.filter { row in
                guard let remoteID = row.remoteID, unavailable.contains(remoteID) else { return true }
                try Self.removeUnavailableTask(row, items: pending[row.localID] ?? [], db: db)
                return false
            }
            let localIDs = Set(rows.map(\.localID))
            // Older pulls could remove the cached task underneath an existing
            // conflict. Its queued payload is still useful for recovering edits.
            for (localID, items) in pending where !localIDs.contains(localID) {
                guard !items.contains(where: {
                    $0.entityType == .task && [.delete, .restore].contains($0.operation)
                }) else { continue }
                try UnavailableTaskRecovery.retain(items, taskLocalID: localID, title: nil, db: db)
            }
            let localIDByRemoteID = Self.reserveTaskLocalIDs(for: remoteTasks, existing: localRows)
            let queuedTargetLocalIDs = try Self.queuedTargetLocalIDs(
                accountID: self.accountID, entityType: .task, db: db,
            )
            try Self.upsertTaskRows(
                for: remoteTasks, accountID: self.accountID, localIDByRemoteID: localIDByRemoteID,
                projectLocalIDByRemoteID: projectLocalIDByRemoteID,
                protectedLocalIDs: queuedTargetLocalIDs, db: db,
            )
            // Attachment lists aren't part of a queued task edit, so they
            // refresh for protected tasks too.
            try self.replacePulledAttachments(
                for: remoteTasks, localIDByRemoteID: localIDByRemoteID,
                revisionsBeforePull: attachmentRevisions, pulledAt: pulledAt, db: db,
            )
            // Keep tasks returned from any successful endpoint so a task
            // moved projects isn't deleted by its old project's stale list.
            try Self.deleteMissingTaskRows(
                localRows.filter { result.fetchedProjectLocalIDs.contains($0.projectLocalID) },
                stillPresentRemoteIDs: stillPresentRemoteIDs,
                protectedLocalIDs: Set(pending.keys),
                db: db,
            )
            try Self.replaceVirtualTaskMemberships(
                result.virtualSnapshots,
                accountID: self.accountID,
                localIDByRemoteID: localIDByRemoteID,
                projectLocalIDByRemoteID: projectLocalIDByRemoteID,
                db: db,
            )
            if result.firstError == nil {
                try SyncStateRecord(accountID: self.accountID, entityType: .task, lastPulledAt: pulledAt).save(db)
            }
        }
    }

    private static func replaceVirtualTaskMemberships(
        _ snapshots: [VirtualTaskSnapshot],
        accountID: UUID,
        localIDByRemoteID: [Int: UUID],
        projectLocalIDByRemoteID: [Int: UUID],
        db: Database,
    ) throws {
        for snapshot in snapshots {
            try VirtualProjectTaskRecord
                .filter(Column("projectLocalID") == snapshot.projectLocalID)
                .deleteAll(db)
            for (position, task) in snapshot.tasks.enumerated() {
                guard let remoteID = task.id.remoteValue,
                      let taskLocalID = localIDByRemoteID[remoteID],
                      let projectRemoteID = task.projectID.remoteValue,
                      projectLocalIDByRemoteID[projectRemoteID] != nil else { continue }
                try VirtualProjectTaskRecord(
                    accountID: accountID,
                    projectLocalID: snapshot.projectLocalID,
                    taskLocalID: taskLocalID,
                    position: position,
                ).save(db)
            }
        }
    }

    static func reserveTaskLocalIDs(
        for remoteTasks: [VikunjaTask],
        existing localRows: [TaskRecord],
    ) -> [Int: UUID] {
        var localIDByRemoteID: [Int: UUID] = Dictionary(
            uniqueKeysWithValues: localRows.compactMap { row in row.remoteID.map { ($0, row.localID) } },
        )
        for task in remoteTasks {
            guard let remoteID = task.id.remoteValue, localIDByRemoteID[remoteID] == nil else { continue }
            localIDByRemoteID[remoteID] = UUID()
        }
        return localIDByRemoteID
    }

    // swiftlint:disable function_parameter_count
    /// Same `protectedLocalIDs` skip as `upsertRows` — see its doc comment.
    /// A task whose project can't be resolved locally (shouldn't happen
    /// given `pullProjects()` always runs first, but defensive against a
    /// task somehow referencing a project this account's pull hasn't seen)
    /// is skipped entirely: `projectLocalID` has no `NULL` to fall back to.
    static func upsertTaskRows(
        for remoteTasks: [VikunjaTask],
        accountID: UUID,
        localIDByRemoteID: [Int: UUID],
        projectLocalIDByRemoteID: [Int: UUID],
        protectedLocalIDs: Set<UUID>,
        db: Database,
    ) throws {
        for task in remoteTasks {
            guard let remoteID = task.id.remoteValue, let localID = localIDByRemoteID[remoteID],
                  let projectRemoteID = task.projectID.remoteValue,
                  let projectLocalID = projectLocalIDByRemoteID[projectRemoteID] else { continue }
            let labelRemoteIDs = task.labels.compactMap(\.id.remoteValue).map(String.init).joined(separator: ",")
            if protectedLocalIDs.contains(localID) {
                guard var existing = try TaskRecord.fetchOne(db, key: localID) else { continue }
                existing.serverUpdatedAt = task.updated
                // Label association isn't part of the local edit being
                // protected here (that's core fields only), so this still
                // refreshes freely - same reasoning as `serverUpdatedAt`.
                existing.labelRemoteIDs = labelRemoteIDs
                try existing.save(db)
                // Pulls observe the server; they never change an edit's base.
                // That base lives in its payload until a known write succeeds.
                // Relation association isn't part of the local edit being
                // protected either - same reasoning as `labelRemoteIDs`.
                try Self.replaceRelationRows(for: localID, accountID: accountID, task: task, db: db)
                continue
            }
            let row = TaskRecord(
                localID: localID,
                accountID: accountID,
                remoteID: remoteID,
                title: task.title,
                description: task.description,
                isDone: task.isDone,
                dueDate: task.dueDate,
                priority: task.priority.rawValue,
                projectLocalID: projectLocalID,
                serverUpdatedAt: task.updated,
                labelRemoteIDs: labelRemoteIDs,
            )
            // The task row has to exist before its relations: `taskRelation`
            // has a foreign key on `task.localID`, so inserting a relation
            // for a newly pulled task first used to fail on a cache miss.
            try row.save(db)
            try Self.replaceRelationRows(for: localID, accountID: accountID, task: task, db: db)
            try TaskReminderRecord.replace(
                for: localID, accountID: accountID, reminders: task.reminders, db: db,
            )
        }
    }

    // swiftlint:enable function_parameter_count

    /// Fully replaces one task's cached relation set — delete then
    /// re-insert, rather than diffing - since the server's `related_tasks`
    /// map returned alongside the task is itself already the full set, same
    /// "full reconciliation" approach `pullProjects`/`pullLabels` take for
    /// their own tables.
    private static func replaceRelationRows(
        for localID: UUID,
        accountID: UUID,
        task: VikunjaTask,
        db: Database,
    ) throws {
        try TaskRelationRecord.filter(Column("taskLocalID") == localID).deleteAll(db)
        var relations: [(kind: RelationKind, relation: TaskRelation)] = []
        relations += task.subtasks.map { (kind: .subtask, relation: $0) }
        relations += task.dependsOn.map { (kind: .blocked, relation: $0) }
        relations += task.blocks.map { (kind: .blocking, relation: $0) }
        for (kind, kindRelations) in task.otherRelations {
            relations += kindRelations.map { (kind: kind, relation: $0) }
        }
        for (kind, relation) in relations {
            guard let otherTaskRemoteID = relation.id.remoteValue,
                  let otherProjectRemoteID = relation.projectID.remoteValue else { continue }
            let row = TaskRelationRecord(
                localID: UUID(), accountID: accountID, taskLocalID: localID, kind: kind,
                otherTaskRemoteID: otherTaskRemoteID, otherProjectRemoteID: otherProjectRemoteID,
                title: relation.title, isDone: relation.isDone,
            )
            try row.insert(db)
        }
    }

    private static func deleteMissingTaskRows(
        _ localRows: [TaskRecord],
        stillPresentRemoteIDs: Set<Int>,
        protectedLocalIDs: Set<UUID>,
        db: Database,
    ) throws {
        for row in localRows where !protectedLocalIDs.contains(row.localID) {
            guard let remoteID = row.remoteID, !stillPresentRemoteIDs.contains(remoteID) else { continue }
            // The task's comment rows go with it via the FK cascade, so any
            // comment mutation still queued for one of them can never be
            // addressed again — drop it here instead of leaving it to defer
            // forever.
            let commentLocalIDs = try Set(
                TaskCommentRecord.fetchAll(db)
                    .filter { $0.accountID == row.accountID && $0.taskLocalID == row.localID }
                    .map(\.localID),
            )
            try MutationQueueRecord.fetchAll(db)
                .filter {
                    $0.accountID == row.accountID && $0.entityType == .comment
                        && commentLocalIDs.contains($0.targetLocalID)
                        && ($0.status == .pending || $0.status == .failed)
                }
                .forEach { try $0.delete(db) }
            try row.delete(db)
        }
    }

    // MARK: - Draining task mutations

    /// Same shape as `drainProjectMutations()`, including the conflict
    /// re-pull: a task mutation can be flagged `.conflicted` in
    /// `drainTaskUpdate`, exactly like a project's.
    public func drainTaskMutations(onlyTaskID: EntityID? = nil) async throws {
        // A pull may have brought the server back in line with a conflicted
        // edit, and this pass's own pushes can do the same. Each cleared edit
        // drains normally in the pass that follows, at most once more.
        try await localStore.write { db in try TaskConflictLifecycle.reevaluate(accountID: self.accountID, db: db) }
        try await drainQueuedTaskMutations(onlyTaskID: onlyTaskID)
        let cleared = try await localStore.write { db in
            try TaskConflictLifecycle.reevaluate(accountID: self.accountID, db: db)
        }
        if cleared {
            try await drainQueuedTaskMutations(onlyTaskID: onlyTaskID)
        }
    }

    private func drainQueuedTaskMutations(onlyTaskID: EntityID?) async throws {
        try await recoverTaskBulkUpdates()
        try await recoverKanbanCreations()
        try await recoverKanbanMoves()
        try await recoverKanbanPositions()
        let items = try await localStore.read { db in
            let targetLocalID = try onlyTaskID.flatMap { id in
                try TaskRecord.filter(Column("accountID") == self.accountID).fetchAll(db)
                    .first { id == .local($0.localID) || id == $0.remoteID.map(EntityID.remote) }?.localID
            }
            return try MutationQueueRecord.fetchAll(db)
                .filter {
                    $0.accountID == self.accountID && $0.entityType == .task
                        && (onlyTaskID == nil || $0.targetLocalID == targetLocalID)
                        && ($0.status == .pending || $0.status == .failed) && !$0.needsConflictResolution
                }
                .sorted { ($0.trashDrainOrder, $0.id ?? 0) < ($1.trashDrainOrder, $1.id ?? 0) }
        }
        guard !items.isEmpty else { return }
        let uploadsBeforeDeleting = await uploadsWorkBeforeDeleting()
        var flaggedNewConflict = false
        var drainedBatches: Set<UUID> = []
        for snapshot in items {
            try Task.checkCancellation()
            // A mutation may have been replaced or rebased while an earlier
            // request was in flight. Always drain its current durable value.
            guard let item = try await localStore.read({ db in
                try MutationQueueRecord.fetchOne(db, key: snapshot.id)
            }), item.status != .inFlight, !item.needsConflictResolution,
            try await !isHeldByTrash(item, uploadsBeforeDeleting: uploadsBeforeDeleting) else { continue }
            if item.operation.isBulkTaskChange {
                let intent = try TaskBulkIntent(item: item)
                if drainedBatches.insert(intent.batchID).inserted, try await drainTaskBulkBatch(intent.batchID) {
                    flaggedNewConflict = true
                }
                continue
            }
            // Evaluate each drain before checking its outcome; a `where` filter
            // would skip the work that determines whether there is a conflict.
            if try await drainTask(item) == .conflicted {
                flaggedNewConflict = true
            }
        }
        if flaggedNewConflict {
            try? await pullTasks()
        }
    }

    private func drainTask(_ queued: MutationQueueRecord) async throws -> DrainOutcome {
        var item = queued
        if item.operation == .delete {
            // Comments drain after tasks, but these have to arrive first.
            try await drainCommentMutations(taskLocalID: item.targetLocalID)
            guard let claimed = try await claimDeletion(item) else { return .skipped }
            item = claimed
        }
        do {
            switch item.operation {
            case .setCompletion, .setDueDate: return .skipped
            case .setTaskPosition: return try await drainKanbanPosition(item)
            case .moveBucket: return try await drainKanbanMove(item)
            case .create: return try await drainTaskCreate(item)
            case .update: return try await drainTaskUpdate(item)
            case .delete: return try await drainTaskDelete(item)
            case .restore: return try await drainTaskRestore(item)
            case .addLabel: return try await drainTaskLabelMutation(item, isAdding: true)
            case .removeLabel: return try await drainTaskLabelMutation(item, isAdding: false)
            case .addRelation: return try await drainTaskRelationMutation(item, isAdding: true)
            case .removeRelation: return try await drainTaskRelationMutation(item, isAdding: false)
            }
        } catch {
            if error is CancellationError {
                throw error
            }
            try await markFailed(item, error: error)
            return .skipped
        }
    }

    private func drainTaskCreate(_ item: MutationQueueRecord) async throws -> DrainOutcome {
        guard let payload: TaskCreateOrUpdatePayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        let resolvedProjectID = try await localStore.read { db in
            try Self.resolveRemoteID(forLocalID: payload.projectLocalID, db: db)
        }
        guard let resolvedProjectID else {
            return .deferred // The project hasn't synced yet — retry this item on a later pass.
        }
        let task = VikunjaTask(
            id: .local(item.targetLocalID),
            title: payload.title,
            description: payload.description,
            isDone: payload.isDone,
            dueDate: payload.dueDate,
            priority: VikunjaTask.Priority(rawValue: payload.priority) ?? .unset,
            projectID: .remote(resolvedProjectID),
            reminders: payload.reminders ?? [],
        )
        if let destination = payload.kanbanDestination {
            return try await drainKanbanCreation(item, task: task, destination: destination)
        }
        let created = try await taskRepository.create(task)
        try await applyTaskPushResult(created, deleting: item)
        return .pushed
    }

    private func drainTaskUpdate(_ item: MutationQueueRecord) async throws -> DrainOutcome {
        guard let payload: TaskCreateOrUpdatePayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        let (currentRow, resolvedProjectID) = try await localStore.read { db in
            let row = try TaskRecord.fetchOne(db, key: item.targetLocalID)
            let projectID = try Self.resolveRemoteID(forLocalID: payload.projectLocalID, db: db)
            return (row, projectID)
        }
        guard let currentRow, let remoteID = currentRow.remoteID else {
            return .skipped // Not synced yet — there's nothing server-side to update.
        }
        guard let resolvedProjectID else {
            return .deferred // The new project hasn't synced yet — retry this item on a later pass.
        }
        var serverFields: (fields: Set<TaskEditableField>, task: VikunjaTask)?
        var conflicted = false
        if let base = payload.baseFields {
            guard let current = try await fetchTaskForEdit(localID: item.targetLocalID, remoteID: remoteID) else {
                return .skipped
            }
            try Task.checkCancellation()
            let fields = try await localStore.read { db in
                try TaskEditableFields.server(current, accountID: self.accountID, db: db)
            }
            let local = TaskEditableFields(payload)
            switch TaskEditMerge.merge(base: base, local: local, server: fields) {
            case let .merged(fields):
                serverFields = (fields, current)
            case .alreadyApplied:
                try await applyTaskPushResult(current, deleting: item)
                return .pushed
            case .conflict:
                // Fields only this edit changed don't wait for the person:
                // push them now and leave only the colliding fields queued.
                let localOnly = TaskEditableField.allCases.filter { field in
                    fields?.hasSameValue(as: base, for: field) == true && !local.hasSameValue(as: base, for: field)
                }
                guard !localOnly.isEmpty else {
                    try await flagTaskConflict(item, server: current)
                    return .conflicted
                }
                serverFields = (Set(TaskEditableField.allCases).subtracting(localOnly), current)
                conflicted = true
            }
        } else if let baseUpdatedAt = payload.baseUpdatedAt, let serverUpdatedAt = currentRow.serverUpdatedAt,
                  serverUpdatedAt.timeIntervalSince(baseUpdatedAt) > 1 {
            try await flagConflict(item)
            return .conflicted
        }
        let task = Self.taskToPush(
            payload, remoteID: remoteID, projectID: resolvedProjectID, serverFields: serverFields,
        )
        guard let updated = try await pushTaskEdit(task, item: item, remoteID: remoteID) else { return .skipped }
        if conflicted {
            try await flagTaskConflict(item, server: updated, afterPushingFrom: currentRow.projectLocalID)
            return .conflicted
        }
        try await applyTaskPushResult(updated, deleting: item)
        return .pushed
    }

    private func pushTaskEdit(
        _ task: VikunjaTask, item: MutationQueueRecord, remoteID: Int,
    ) async throws -> VikunjaTask? {
        do {
            return try await taskRepository.update(task)
        } catch VikunjaError.notFound {
            // The update can also return 404 for a related resource.
            if try await fetchTaskForEdit(localID: item.targetLocalID, remoteID: remoteID) == nil {
                return nil
            }
            throw VikunjaError.notFound
        }
    }

    /// The queued edit as a full task, with `serverFields` taken from the
    /// server's current task.
    private static func taskToPush(
        _ payload: TaskCreateOrUpdatePayload, remoteID: Int, projectID: Int,
        serverFields: (fields: Set<TaskEditableField>, task: VikunjaTask)?,
    ) -> VikunjaTask {
        var task = VikunjaTask(
            id: .remote(remoteID),
            title: payload.title,
            description: payload.description,
            isDone: payload.isDone,
            dueDate: payload.dueDate,
            priority: VikunjaTask.Priority(rawValue: payload.priority) ?? .unset,
            projectID: .remote(projectID),
            reminders: payload.reminders ?? [],
        )
        if let serverFields {
            for field in serverFields.fields {
                field.copy(from: serverFields.task, to: &task)
            }
        }
        return task
    }

    private func drainTaskDelete(_ item: MutationQueueRecord) async throws -> DrainOutcome {
        guard let payload: TaskDeletePayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        do {
            try await taskRepository.delete(id: .remote(payload.remoteID))
        } catch VikunjaError.notFound {
            // An earlier attempt or another client already completed the deletion.
        }
        try await localStore.write { db in
            // Undone while the request was in flight: the queued restore needs
            // the local copy.
            guard try TrashQueue.isCurrent(item, db: db) else { return }
            let pending = try UnavailableTaskRecovery.pendingItems(accountID: self.accountID, db: db)
            let items = pending[item.targetLocalID] ?? []
            if let row = try TaskRecord.fetchOne(db, key: item.targetLocalID) {
                try Self.removeUnavailableTask(row, items: items, db: db)
            } else {
                for item in items {
                    try item.delete(db)
                }
            }
        }
        return .pushed
    }

    /// `addLabel`/`removeLabel` queued against `targetLocalID` (the task),
    /// with `payload.labelLocalID` identifying the label - mirrors
    /// `drainTaskCreate`'s `payload.projectLocalID` dependency-ordering:
    /// either side still only local-so-far simply defers this item to the
    /// next drain pass instead of failing it.
    private func drainTaskLabelMutation(_ item: MutationQueueRecord, isAdding: Bool) async throws -> DrainOutcome {
        guard let payload: TaskLabelMutationPayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        let (taskRemoteID, labelRemoteID) = try await localStore.read { db in
            let taskRemoteID = try TaskRecord.fetchOne(db, key: item.targetLocalID)?.remoteID
            let labelRemoteID = try LabelRecord.fetchOne(db, key: payload.labelLocalID)?.remoteID
            return (taskRemoteID, labelRemoteID)
        }
        guard let taskRemoteID, let labelRemoteID else {
            return .deferred // The task or label hasn't synced yet — retry this item on a later pass.
        }
        if isAdding {
            try await labelRepository.addLabel(.remote(labelRemoteID), toTask: .remote(taskRemoteID))
        } else {
            try await labelRepository.removeLabel(.remote(labelRemoteID), fromTask: .remote(taskRemoteID))
        }
        try await localStore.write { db in
            if var row = try TaskRecord.fetchOne(db, key: item.targetLocalID) {
                // The push just made this true server-side, but every screen
                // reads a task's labels from this cache (see its doc
                // comment), which otherwise only catches up on the next
                // `pullTasks()` — patch it now instead of leaving it stale
                // until then.
                var ids = row.labelRemoteIDs.split(separator: ",").compactMap { Int($0) }
                if isAdding {
                    if !ids.contains(labelRemoteID) {
                        ids.append(labelRemoteID)
                    }
                } else {
                    ids.removeAll { $0 == labelRemoteID }
                }
                row.labelRemoteIDs = ids.map(String.init).joined(separator: ",")
                try row.save(db)
                try KanbanViewRecord.markAutomaticMembershipForRefresh(
                    accountID: item.accountID, projectIDs: [row.projectLocalID], db: db,
                )
            }
            try item.delete(db)
        }
        return .pushed
    }

    /// `addRelation`/`removeRelation` queued against `targetLocalID` (the
    /// task), with `payload.otherTaskLocalID`/`payload.kind` identifying the
    /// other side - mirrors `drainTaskLabelMutation`'s dependency-ordering,
    /// except both the task *and* the other task can still be only
    /// local-so-far (a relation can be queued between two tasks both
    /// created offline), so both are resolved here, not just one.
    private func drainTaskRelationMutation(_ item: MutationQueueRecord, isAdding: Bool) async throws -> DrainOutcome {
        guard let payload: TaskRelationMutationPayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        let isBlocked = try await localStore.write { db in
            guard try MutationQueueRecord.fetchOne(db, key: item.id) != nil else { return true }
            guard try TaskRecord.fetchOne(db, key: item.targetLocalID) != nil,
                  try TaskRecord.fetchOne(db, key: payload.otherTaskLocalID) != nil else {
                try item.delete(db)
                return true
            }
            let hidden = try OfflineTaskRepository.pendingDeleteTargetLocalIDs(accountID: self.accountID, db: db)
            return hidden.contains(item.targetLocalID) || hidden.contains(payload.otherTaskLocalID)
        }
        guard !isBlocked else { return .deferred }
        guard let resolved = try await localStore.read({ db in
            try Self.resolveRelationMutationRows(
                taskLocalID: item.targetLocalID, otherTaskLocalID: payload.otherTaskLocalID, db: db,
            )
        }) else {
            return .deferred // The task, the other task, or either's project hasn't synced yet.
        }
        if isAdding {
            try await relationRepository.addRelation(
                kind: payload.kind, otherTaskID: .remote(resolved.otherTaskRemoteID),
                toTask: .remote(resolved.taskRemoteID),
            )
        } else {
            try await relationRepository.removeRelation(
                kind: payload.kind, otherTaskID: .remote(resolved.otherTaskRemoteID),
                fromTask: .remote(resolved.taskRemoteID),
            )
        }
        try await localStore.write { db in
            // A deletion or recovery can finish while the request is in flight.
            // Never recreate a relation after either local endpoint was removed.
            guard try MutationQueueRecord.fetchOne(db, key: item.id) != nil,
                  try TaskRecord.fetchOne(db, key: item.targetLocalID) != nil,
                  try TaskRecord.fetchOne(db, key: payload.otherTaskLocalID) != nil else { return }
            try Self.patchRelationCache(
                isAdding: isAdding, kind: payload.kind, taskLocalID: item.targetLocalID,
                otherTaskLocalID: payload.otherTaskLocalID, resolved: resolved, accountID: self.accountID, db: db,
            )
            try item.delete(db)
        }
        return .pushed
    }

    private struct ResolvedRelationMutation {
        let taskRemoteID: Int
        let taskProjectRemoteID: Int
        let taskTitle: String
        let taskIsDone: Bool
        let otherTaskRemoteID: Int
        let otherProjectRemoteID: Int
        let otherTitle: String
        let otherIsDone: Bool
    }

    private static func resolveRelationMutationRows(
        taskLocalID: UUID, otherTaskLocalID: UUID, db: Database,
    ) throws -> ResolvedRelationMutation? {
        guard let taskRow = try TaskRecord.fetchOne(db, key: taskLocalID), let taskRemoteID = taskRow.remoteID,
              let otherTaskRow = try TaskRecord.fetchOne(db, key: otherTaskLocalID),
              let otherTaskRemoteID = otherTaskRow.remoteID,
              let taskProjectRemoteID = try ProjectRecord.fetchOne(db, key: taskRow.projectLocalID)?.remoteID,
              let otherProjectRemoteID = try ProjectRecord.fetchOne(db, key: otherTaskRow.projectLocalID)?.remoteID
        else {
            return nil
        }
        return ResolvedRelationMutation(
            taskRemoteID: taskRemoteID, taskProjectRemoteID: taskProjectRemoteID, taskTitle: taskRow.title,
            taskIsDone: taskRow.isDone, otherTaskRemoteID: otherTaskRemoteID,
            otherProjectRemoteID: otherProjectRemoteID, otherTitle: otherTaskRow.title,
            otherIsDone: otherTaskRow.isDone,
        )
    }

    // swiftlint:disable function_parameter_count
    /// Patches the `taskRelation` cache on both sides of a successful push —
    /// the push just made this true server-side, but every screen reads a
    /// task's relations from this cache (see `TaskRelationRecord`'s doc
    /// comment), which otherwise only catches up on the next `pullTasks()`.
    /// Both sides because Vikunja's relations are bidirectional under
    /// paired kinds (`subtask`/`parenttask`, `blocking`/`blocked`, ...) -
    /// without this, the other task's own relation list would show nothing
    /// until its own next pull. Deletes any existing match before inserting
    /// rather than a blind insert, so a retry after a response that
    /// succeeded server-side but was lost locally can't violate the unique
    /// index.
    private static func patchRelationCache(
        isAdding: Bool, kind: RelationKind, taskLocalID: UUID, otherTaskLocalID: UUID,
        resolved: ResolvedRelationMutation, accountID: UUID, db: Database,
    ) throws {
        let inverseKind = Self.inverseKind(kind)
        try TaskRelationRecord
            .filter(Column("taskLocalID") == taskLocalID && Column("kind") == kind.rawValue
                && Column("otherTaskRemoteID") == resolved.otherTaskRemoteID)
            .deleteAll(db)
        try TaskRelationRecord
            .filter(Column("taskLocalID") == otherTaskLocalID && Column("kind") == inverseKind.rawValue
                && Column("otherTaskRemoteID") == resolved.taskRemoteID)
            .deleteAll(db)
        guard isAdding else { return }
        let forward = TaskRelationRecord(
            localID: UUID(), accountID: accountID, taskLocalID: taskLocalID, kind: kind,
            otherTaskRemoteID: resolved.otherTaskRemoteID, otherProjectRemoteID: resolved.otherProjectRemoteID,
            title: resolved.otherTitle, isDone: resolved.otherIsDone,
        )
        try forward.insert(db)
        let mirror = TaskRelationRecord(
            localID: UUID(), accountID: accountID, taskLocalID: otherTaskLocalID, kind: inverseKind,
            otherTaskRemoteID: resolved.taskRemoteID, otherProjectRemoteID: resolved.taskProjectRemoteID,
            title: resolved.taskTitle, isDone: resolved.taskIsDone,
        )
        try mirror.insert(db)
    }

    // swiftlint:enable function_parameter_count

    /// The relation kind the other side of a pair sees once this one is
    /// created — e.g. A's `subtask` B implies B's `parenttask` A. `related`
    /// is its own inverse (Vikunja doesn't distinguish direction for it).
    private static func inverseKind(_ kind: RelationKind) -> RelationKind {
        switch kind {
        case .subtask: .parenttask
        case .parenttask: .subtask
        case .blocking: .blocked
        case .blocked: .blocking
        case .duplicateof: .duplicates
        case .duplicates: .duplicateof
        case .precedes: .follows
        case .follows: .precedes
        case .copiedfrom: .copiedto
        case .copiedto: .copiedfrom
        case .related: .related
        }
    }

    func applyTaskPushResult(_ task: VikunjaTask, deleting item: MutationQueueRecord) async throws {
        try await localStore.write { db in
            try Self.applyTaskPushResult(task, deleting: item, db: db)
        }
    }

    static func applyTaskPushResult(_ task: VikunjaTask, deleting item: MutationQueueRecord, db: Database) throws {
        guard let remoteID = task.id.remoteValue else { throw VikunjaError.notFound }
        var applyReminders = false
        if var row = try TaskRecord.fetchOne(db, key: item.targetLocalID) {
            let serverFields = try TaskEditableFields.server(task, accountID: item.accountID, db: db)
            var affectedProjects: Set<UUID> = [row.projectLocalID]
            if let destination = serverFields?.projectLocalID {
                affectedProjects.insert(destination)
            }
            if item.operation == .update,
               let payload = try decode(TaskCreateOrUpdatePayload.self, from: item.payload),
               let origin = payload.baseFields?.projectLocalID {
                affectedProjects.insert(origin)
            }
            try KanbanViewRecord.markAutomaticMembershipForRefresh(
                accountID: item.accountID, projectIDs: affectedProjects, db: db,
            )
            row.remoteID = remoteID
            row.serverUpdatedAt = task.updated
            let queued = try MutationQueueRecord.filter(Column("targetLocalID") == row.localID).fetchAll(db)
            // A conflicted task edit no longer owns the row's values, matching
            // the pull's protection rule, so it doesn't hold back this result.
            let hasNewerIntent = queued.contains {
                $0.id != item.id
                    && [.create, .update, .moveBucket, .setTaskPosition, .delete, .setCompletion, .setDueDate]
                    .contains($0.operation)
                    && (!$0.needsConflictResolution || [.moveBucket, .setTaskPosition].contains($0.operation))
            } || queued.first(where: { $0.id == item.id })?.payload != item.payload
            applyReminders = !hasNewerIntent
            if !hasNewerIntent {
                let completionChanged = row.isDone != task.isDone
                let projectID = serverFields?.projectLocalID
                let projectChanged = projectID.map { $0 != row.projectLocalID } ?? false
                row.title = task.title
                row.description = task.description
                row.priority = task.priority.rawValue
                if let projectID {
                    row.projectLocalID = projectID
                }
                row.isDone = task.isDone
                row.dueDate = task.dueDate
                if completionChanged || projectChanged {
                    try KanbanLocalMutations.applyCompletion(row, validateCapacity: false, db: db)
                }
            }
            try row.save(db)
            try KanbanLocalMutations.rebaseMoves(task, localID: row.localID, db: db)
        } else if item.operation == .create {
            try Self.enqueueCompensatingDelete(item, remoteID: remoteID, db: db)
        }
        if applyReminders {
            try TaskReminderRecord.replace(
                for: item.targetLocalID, accountID: item.accountID, reminders: task.reminders, db: db,
            )
        }
        try Self.completePush(item, updatedAt: task.updated, task: task, db: db)
        try rebaseTaskBulkIntents(after: item, task: task, db: db)
    }
}

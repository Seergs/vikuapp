import Foundation
import GRDB
import VikunjaCore

/// Local-first `TaskRepositoryProtocol` — same shape as
/// `OfflineProjectRepository`, minus the hierarchy machinery projects need
/// (a task has no children of its own), but keeping project's conflict-
/// detection machinery, unlike `OfflineLabelRepository`: Vikunja's task API
/// exposes `updated`, so `drainTaskUpdate` has a real baseline to compare a
/// queued edit against.
public actor OfflineTaskRepository: TaskRepositoryProtocol, TaskBulkUpdateRepositoryProtocol,
    TaskSearchRepositoryProtocol {
    let localStore: LocalStore
    let accountID: UUID
    private let syncRequester: SyncRequesting

    public init(localStore: LocalStore, accountID: UUID, syncRequester: SyncRequesting) {
        self.localStore = localStore
        self.accountID = accountID
        self.syncRequester = syncRequester
    }

    public func fetchTasks(projectID: EntityID) async throws -> [VikunjaTask] {
        try await localStore.read { db in
            let projectRows = try Self.projectRows(self.accountID, db: db)
            guard let projectLocalID = Self.resolveProjectLocalID(matching: projectID, in: projectRows) else {
                return []
            }
            let taskRows = try Self.accountRows(self.accountID, db: db)
            let rows: [TaskRecord]
            if let remoteID = projectID.remoteValue, remoteID < 0 {
                let memberships = try VirtualProjectTaskRecord.fetchAll(db)
                    .filter { $0.accountID == self.accountID && $0.projectLocalID == projectLocalID }
                    .sorted { $0.position < $1.position }
                let rowsByLocalID = Dictionary(uniqueKeysWithValues: taskRows.map { ($0.localID, $0) })
                rows = memberships.compactMap { rowsByLocalID[$0.taskLocalID] }
            } else {
                rows = taskRows.filter { $0.projectLocalID == projectLocalID }
            }
            let hiddenLocalIDs = try Self.pendingDeleteTargetLocalIDs(accountID: self.accountID, db: db)
            let context = try Self.makeAssemblyContext(accountID: self.accountID, projectRows: projectRows, db: db)
            return rows
                .filter { !hiddenLocalIDs.contains($0.localID) }
                .map { Self.task(from: $0, context: context) }
        }
    }

    public func fetchTask(id: EntityID) async throws -> VikunjaTask {
        try await readTask(id: id)
    }

    private func readTask(id: EntityID) async throws -> VikunjaTask {
        try await localStore.read { db in
            let rows = try Self.accountRows(self.accountID, db: db)
            guard let row = Self.findRow(matching: id, in: rows) else { throw VikunjaError.notFound }
            let hiddenLocalIDs = try Self.pendingDeleteTargetLocalIDs(accountID: self.accountID, db: db)
            guard !hiddenLocalIDs.contains(row.localID) else { throw VikunjaError.notFound }
            let context = try Self.makeAssemblyContext(accountID: self.accountID, db: db)
            return Self.task(from: row, context: context)
        }
    }

    public func create(_ task: VikunjaTask) async throws -> VikunjaTask {
        let localID = UUID()
        let created = try await localStore.write { db in
            let projectRows = try Self.projectRows(self.accountID, db: db)
            guard let projectLocalID = Self.resolveProjectLocalID(matching: task.projectID, in: projectRows) else {
                throw VikunjaError.notFound
            }
            try TaskRecord(
                localID: localID,
                accountID: self.accountID,
                remoteID: nil,
                title: task.title,
                description: task.description,
                isDone: task.isDone,
                dueDate: task.dueDate,
                priority: task.priority.rawValue,
                projectLocalID: projectLocalID,
                serverUpdatedAt: nil,
            ).insert(db)
            guard let row = try TaskRecord.fetchOne(db, key: localID) else { throw VikunjaError.notFound }
            try KanbanLocalMutations.applyCompletion(row, db: db)
            try TaskReminderRecord.replace(
                for: localID, accountID: self.accountID, reminders: task.reminders, db: db,
            )
            let payload = TaskCreateOrUpdatePayload(
                title: task.title,
                description: task.description,
                isDone: task.isDone,
                dueDate: task.dueDate,
                priority: task.priority.rawValue,
                projectLocalID: projectLocalID,
                baseUpdatedAt: nil,
                reminders: task.reminders,
            )
            try Self.enqueueOrCoalesce(context: EnqueueContext(
                operation: .create,
                targetLocalID: localID,
                accountID: self.accountID,
                payload: payload,
                baseUpdatedAt: nil,
            ), db: db)
            let context = try Self.makeAssemblyContext(accountID: self.accountID, projectRows: projectRows, db: db)
            return Self.task(from: row, context: context)
        }
        await triggerDrainIfOnline()
        // Sync may already have assigned a remote ID. A read interrupted after
        // commit should still report the durable local save to the caller.
        return await (try? readTask(id: created.id)) ?? created
    }

    public func update(_ task: VikunjaTask) async throws -> VikunjaTask {
        try await localStore.write { db in
            let rows = try Self.accountRows(self.accountID, db: db)
            guard var row = Self.findRow(matching: task.id, in: rows) else { throw VikunjaError.notFound }
            let baseline = try TaskEditBaseline.capture(row, db: db)
            let previous = try TaskEditableFields.cached(row, db: db)
            let projectRows = try Self.projectRows(self.accountID, db: db)
            guard let projectLocalID = Self.resolveProjectLocalID(matching: task.projectID, in: projectRows) else {
                throw VikunjaError.notFound
            }
            let projectChanged = row.projectLocalID != projectLocalID
            if projectChanged {
                row.identifier = nil
                try MutationQueueRecord.filter(Column("targetLocalID") == row.localID)
                    .filter([MutationOperation.moveBucket.rawValue, MutationOperation.setTaskPosition.rawValue]
                        .contains(Column("operation")))
                    .filter(Column("status") != MutationStatus.inFlight.rawValue).deleteAll(db)
            }
            let completionChanged = row.isDone != task.isDone
            try Self.dropSupersededBulkIntents(for: row, editedTo: task, db: db)
            row.title = task.title
            row.description = task.description
            row.isDone = task.isDone
            row.dueDate = task.dueDate
            row.priority = task.priority.rawValue
            row.projectLocalID = projectLocalID
            try row.save(db)
            if completionChanged || projectChanged {
                try KanbanLocalMutations.applyCompletion(row, db: db)
            }
            try TaskReminderRecord.replace(
                for: row.localID, accountID: self.accountID, reminders: task.reminders, db: db,
            )

            try Self.enqueueTaskEdit(
                row, baseline: baseline, previous: previous, reminders: task.reminders, db: db,
            )
        }
        await triggerDrainIfOnline()
        return try await readTask(id: task.id)
    }

    private static func enqueueTaskEdit(
        _ row: TaskRecord, baseline: TaskEditBaseline, previous: TaskEditableFields,
        reminders: [TaskReminder], db: Database,
    ) throws {
        let payload = TaskCreateOrUpdatePayload(
            title: row.title,
            description: row.description,
            isDone: row.isDone,
            dueDate: row.dueDate,
            priority: row.priority,
            projectLocalID: row.projectLocalID,
            baseUpdatedAt: baseline.updatedAt,
            baseFields: baseline.fields,
            reminders: reminders,
        )
        // A task without a remote identity must update its pending create.
        let operation: MutationOperation = row.remoteID == nil ? .create : .update
        if operation == .update {
            try TaskConflictLifecycle.adoptNewerEdit(
                payload, previous: previous, targetLocalID: row.localID, accountID: row.accountID, db: db,
            )
        }
        try enqueueOrCoalesce(context: EnqueueContext(
            operation: operation,
            targetLocalID: row.localID,
            accountID: row.accountID,
            payload: payload,
            baseUpdatedAt: baseline.updatedAt,
        ), db: db)
    }

    /// A full edit carries the newest value of each changed field, so a
    /// pending bulk intent for that field is obsolete. In-flight intent stays
    /// until its acknowledgement.
    private static func dropSupersededBulkIntents(
        for row: TaskRecord, editedTo task: VikunjaTask, db: Database,
    ) throws {
        var superseded: [MutationOperation] = []
        if row.isDone != task.isDone {
            superseded.append(.setCompletion)
        }
        if row.dueDate != task.dueDate {
            superseded.append(.setDueDate)
        }
        guard !superseded.isEmpty else { return }
        try MutationQueueRecord.filter(Column("accountID") == row.accountID)
            .filter(Column("targetLocalID") == row.localID)
            .filter(superseded.map(\.rawValue).contains(Column("operation")))
            .filter(Column("status") != MutationStatus.inFlight.rawValue).deleteAll(db)
    }

    /// Persist the whole selection atomically without waiting for connectivity.
    /// Separate bulk intents leave pending title/date edits intact.
    public func apply(_ change: TaskBulkChange, toTaskIDs taskIDs: [EntityID]) async throws -> [VikunjaTask] {
        guard !taskIDs.isEmpty else { return [] }
        let batchID = UUID()
        let operation = MutationOperation(bulkChange: change)
        let result = try await localStore.write { db in
            let rows = try Self.accountRows(self.accountID, db: db)
            let hidden = try Self.pendingDeleteTargetLocalIDs(accountID: self.accountID, db: db)
            var seen: Set<UUID> = []
            var selected: [TaskRecord] = []
            for id in taskIDs {
                guard let row = Self.findRow(matching: id, in: rows), !hidden.contains(row.localID) else {
                    throw VikunjaError.notFound
                }
                if seen.insert(row.localID).inserted {
                    selected.append(row)
                }
            }
            let createdAt = Date()
            for var row in selected {
                let baseline = try TaskEditBaseline.capture(row, db: db)
                try Self.applyLocally(change, to: &row, db: db)
                try TaskConflictLifecycle.adoptNewerBulkChange(
                    change, targetLocalID: row.localID, accountID: self.accountID, db: db,
                )
                // A newer intent of the same kind replaces a pending one.
                try MutationQueueRecord.filter(Column("accountID") == self.accountID)
                    .filter(Column("targetLocalID") == row.localID)
                    .filter(Column("operation") == operation.rawValue)
                    .filter(Column("status") != MutationStatus.inFlight.rawValue).deleteAll(db)
                let intent = TaskBulkIntent(
                    batchID: batchID, change: change,
                    baseUpdatedAt: baseline.updatedAt, baseFields: baseline.fields,
                )
                var item = try MutationQueueRecord(
                    id: nil, accountID: self.accountID, entityType: .task, operation: operation,
                    targetLocalID: row.localID,
                    payload: intent.encodedPayload(),
                    createdAt: createdAt, retryCount: 0, lastError: nil, status: .pending,
                    needsConflictResolution: false, baseUpdatedAt: baseline.updatedAt,
                )
                try item.insert(db)
            }
            let context = try Self.makeAssemblyContext(accountID: self.accountID, db: db)
            return try selected.map { row in
                let updated = try TaskRecord.fetchOne(db, key: row.localID) ?? row
                return Self.task(from: updated, context: context)
            }
        }
        await triggerDrainIfOnline()
        return result
    }

    /// Changes only the field the bulk change names, plus the cached board
    /// placement that follows from a completion change.
    private static func applyLocally(_ change: TaskBulkChange, to row: inout TaskRecord, db: Database) throws {
        switch change {
        case let .completion(isDone):
            let completionChanged = row.isDone != isDone
            row.isDone = isDone
            try row.save(db)
            if completionChanged {
                try KanbanLocalMutations.applyCompletion(row, db: db)
            }
        case let .dueDate(dueDate):
            // Relative reminders stay as cached until the server's response
            // replaces them; the server recomputes them from the new date.
            row.dueDate = dueDate
            try row.save(db)
        }
    }

    public func delete(id: EntityID) async throws {
        try await localStore.write { db in
            let rows = try Self.accountRows(self.accountID, db: db)
            guard let row = Self.findRow(matching: id, in: rows) else { throw VikunjaError.notFound }

            // Any other mutation still pending (or failed but retryable)
            // against this row, or against one of its comments (which the FK
            // cascade removes with the task), is moot once it's being
            // deleted. Without the comment ids too, a queued comment create
            // would defer forever against a task row that no longer exists.
            let commentLocalIDs = try Set(
                TaskCommentRecord.fetchAll(db)
                    .filter { $0.accountID == self.accountID && $0.taskLocalID == row.localID }
                    .map(\.localID),
            )
            try MutationQueueRecord.fetchAll(db)
                .filter {
                    $0.accountID == self.accountID
                        && ($0.targetLocalID == row.localID || commentLocalIDs.contains($0.targetLocalID))
                        && ($0.status == .pending || $0.status == .failed)
                }
                .forEach { try $0.delete(db) }

            guard let remoteID = row.remoteID else {
                // Never synced - nothing server-side to delete.
                try TaskRelationDeletion.removeReferences(to: row, db: db)
                try row.delete(db)
                return
            }
            let payload = TaskDeletePayload(remoteID: remoteID)
            var item = try MutationQueueRecord(
                id: nil,
                accountID: self.accountID,
                entityType: .task,
                operation: .delete,
                targetLocalID: row.localID,
                payload: Self.encode(payload),
                createdAt: Date(),
                retryCount: 0,
                lastError: nil,
                status: .pending,
                needsConflictResolution: false,
            )
            try item.insert(db)
        }
        await triggerDrainIfOnline()
    }

    public func searchTasks(query: String) async throws -> [VikunjaTask] {
        try await localStore.read { db in
            let rows = try Self.accountRows(self.accountID, db: db)
            let hiddenLocalIDs = try Self.pendingDeleteTargetLocalIDs(accountID: self.accountID, db: db)
            let context = try Self.makeAssemblyContext(accountID: self.accountID, db: db)
            return rows
                .filter { !hiddenLocalIDs.contains($0.localID) && $0.title.localizedCaseInsensitiveContains(query) }
                .map { Self.task(from: $0, context: context) }
        }
    }

    public func searchTasks(matching query: TaskSearchQuery) async throws -> [VikunjaTask] {
        try await localStore.read { db in
            let rows = try Self.accountRows(self.accountID, db: db)
            let hiddenTasks = try Self.pendingDeleteTargetLocalIDs(accountID: self.accountID, db: db)
            let hiddenEntities = try MutationQueueRecord.fetchAll(db).filter {
                $0.accountID == self.accountID && $0.operation == .delete
                    && ($0.status == .pending || $0.status == .failed)
            }
            let hiddenProjects = Set(hiddenEntities.filter { $0.entityType == .project }.map(\.targetLocalID))
            let hiddenLabels = Set(hiddenEntities.filter { $0.entityType == .label }.map(\.targetLocalID))
            let context = try Self.makeAssemblyContext(accountID: self.accountID, db: db)
            let projects = context.projectsByLocalID.values.filter { !hiddenProjects.contains($0.localID) }.map {
                Project(id: $0.remoteID.map(EntityID.remote) ?? .local($0.localID), title: $0.title)
            }
            let labels = context.labelsByLocalID.values.filter { !hiddenLabels.contains($0.localID) }.map {
                Label(
                    id: $0.remoteID.map(EntityID.remote) ?? .local($0.localID), title: $0.title, hexColor: $0.hexColor,
                )
            }
            let tasks = rows.filter {
                !hiddenTasks.contains($0.localID) && !hiddenProjects.contains($0.projectLocalID)
                    && (query.text.isEmpty || $0.title.localizedCaseInsensitiveContains(query.text))
            }.map { Self.task(from: $0, context: context) }
            return query.filter(tasks: tasks, projects: projects, labels: labels)
        }
    }

    private func triggerDrainIfOnline() async {
        await syncRequester.requestSync()
    }

    private static func accountRows(_ accountID: UUID, db: Database) throws -> [TaskRecord] {
        try TaskRecord.fetchAll(db).filter { $0.accountID == accountID }
    }

    private static func projectRows(_ accountID: UUID, db: Database) throws -> [ProjectRecord] {
        try ProjectRecord.fetchAll(db).filter { $0.accountID == accountID }
    }

    private static func projectsByLocalID(_ projectRows: [ProjectRecord]) -> [UUID: ProjectRecord] {
        Dictionary(uniqueKeysWithValues: projectRows.map { ($0.localID, $0) })
    }

    /// Everything `task(from:context:)` needs to resolve one task row's
    /// labels and relations, gathered once per read call (`fetchTasks`/
    /// `readTask`/`searchTasks`) rather than per row.
    struct TaskAssemblyContext {
        let projectsByLocalID: [UUID: ProjectRecord]
        let labelsByRemoteID: [Int: LabelRecord]
        let labelsByLocalID: [UUID: LabelRecord]
        let pendingLabelMutations: [UUID: [(operation: MutationOperation, labelLocalID: UUID)]]
        let hiddenRelationTaskIDs: Set<EntityID>
        let relationsByTaskLocalID: [UUID: [TaskRelationRecord]]
        let remindersByTaskLocalID: [UUID: [TaskReminder]]
        let pendingRelationMutations: [UUID: [PendingRelationMutation]]
        /// The other side of every entry in `pendingRelationMutations`,
        /// under the inverse kind, keyed by the *other* task's local id
        /// instead of the owner's - see `mirrorRelationMutations(_:)`.
        let pendingMirrorRelationMutations: [UUID: [PendingRelationMutation]]
        /// Every task row for this account, keyed by local id — needed to
        /// resolve a pending relation's "other task" display fields
        /// (title/isDone/project), since that task might itself still be
        /// local-only.
        let tasksByLocalID: [UUID: TaskRecord]
        let tasksByRemoteID: [Int: TaskRecord]
    }

    static func makeAssemblyContext(
        accountID: UUID, projectRows: [ProjectRecord]? = nil, db: Database,
    ) throws -> TaskAssemblyContext {
        let projectRows = try projectRows ?? Self.projectRows(accountID, db: db)
        let labelRows = try LabelRecord.fetchAll(db).filter { $0.accountID == accountID }
        let taskRows = try Self.accountRows(accountID, db: db)
        let relationRows = try TaskRelationRecord.fetchAll(db).filter { $0.accountID == accountID }
        let remindersByTaskLocalID = try TaskReminderRecord.remindersByTaskLocalID(accountID: accountID, db: db)
        let pendingRelationMutations = try Self.pendingRelationMutations(accountID: accountID, db: db)
        let hiddenLocalIDs = try Self.pendingDeleteTargetLocalIDs(accountID: accountID, db: db)
        let hiddenRelationTaskIDs = Set(taskRows.filter { hiddenLocalIDs.contains($0.localID) }.flatMap { row in
            [EntityID.local(row.localID)] + (row.remoteID.map { [EntityID.remote($0)] } ?? [])
        })
        return try TaskAssemblyContext(
            projectsByLocalID: Self.projectsByLocalID(projectRows),
            labelsByRemoteID: Dictionary(uniqueKeysWithValues: labelRows.compactMap { row in
                row.remoteID.map { ($0, row) }
            }),
            labelsByLocalID: Dictionary(uniqueKeysWithValues: labelRows.map { ($0.localID, $0) }),
            pendingLabelMutations: Self.pendingLabelMutations(accountID: accountID, db: db),
            hiddenRelationTaskIDs: hiddenRelationTaskIDs,
            relationsByTaskLocalID: Dictionary(grouping: relationRows, by: \.taskLocalID),
            remindersByTaskLocalID: remindersByTaskLocalID,
            pendingRelationMutations: pendingRelationMutations,
            pendingMirrorRelationMutations: Self.mirrorRelationMutations(pendingRelationMutations),
            tasksByLocalID: Dictionary(uniqueKeysWithValues: taskRows.map { ($0.localID, $0) }),
            tasksByRemoteID: Dictionary(uniqueKeysWithValues: taskRows.compactMap { row in
                row.remoteID.map { ($0, row) }
            }),
        )
    }

    /// A task's `addLabel`/`removeLabel` queued but not yet drained -
    /// offline, or waiting on the task/label to resolve first - isn't
    /// reflected in `TaskRecord.labelRemoteIDs` yet, since
    /// `drainTaskLabelMutation` only patches that cache once the push
    /// actually succeeds. Reading it straight from the queue here means a
    /// label attached to a task that's still entirely local (neither side
    /// has a remote id) shows up immediately instead of only after both
    /// sides sync. Keyed by the task's local id (`targetLocalID`).
    private static func pendingLabelMutations(
        accountID: UUID, db: Database,
    ) throws -> [UUID: [(operation: MutationOperation, labelLocalID: UUID)]] {
        let items = try MutationQueueRecord.fetchAll(db).filter {
            $0.accountID == accountID && $0.entityType == .task
                && ($0.operation == .addLabel || $0.operation == .removeLabel)
                && ($0.status == .pending || $0.status == .failed)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var result: [UUID: [(operation: MutationOperation, labelLocalID: UUID)]] = [:]
        for item in items {
            guard let data = item.payload?.data(using: .utf8),
                  let payload = try? decoder.decode(TaskLabelMutationPayload.self, from: data) else { continue }
            result[item.targetLocalID, default: []].append((item.operation, payload.labelLocalID))
        }
        return result
    }

    struct PendingRelationMutation {
        let operation: MutationOperation
        let kind: RelationKind
        let otherTaskLocalID: UUID
    }

    /// Same reasoning as `pendingLabelMutations`, for `addRelation`/
    /// `removeRelation` - a relation queued but not yet drained isn't
    /// reflected in the `taskRelation` cache table yet, since
    /// `drainTaskRelationMutation` only patches it once the push succeeds.
    private static func pendingRelationMutations(
        accountID: UUID, db: Database,
    ) throws -> [UUID: [PendingRelationMutation]] {
        let items = try MutationQueueRecord.fetchAll(db).filter {
            $0.accountID == accountID && $0.entityType == .task
                && ($0.operation == .addRelation || $0.operation == .removeRelation)
                && ($0.status == .pending || $0.status == .failed)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var result: [UUID: [PendingRelationMutation]] = [:]
        for item in items {
            guard let data = item.payload?.data(using: .utf8),
                  let payload = try? decoder.decode(TaskRelationMutationPayload.self, from: data) else { continue }
            let mutation = PendingRelationMutation(
                operation: item.operation, kind: payload.kind, otherTaskLocalID: payload.otherTaskLocalID,
            )
            result[item.targetLocalID, default: []].append(mutation)
        }
        return result
    }

    /// Builds the other side of every entry in `forward` - a relation is
    /// bidirectional under paired kinds (same as `SyncEngine`'s own
    /// `patchRelationCache`), so a pending `addRelation`/`removeRelation`
    /// queued from task A's perspective must also show up on task B's own
    /// screen, under the inverse kind, before either side has even synced -
    /// otherwise B shows nothing until A's mutation drains and a pull or app
    /// restart catches B up. Keyed by the *other* task's local id.
    private static func mirrorRelationMutations(
        _ forward: [UUID: [PendingRelationMutation]],
    ) -> [UUID: [PendingRelationMutation]] {
        var result: [UUID: [PendingRelationMutation]] = [:]
        for (ownerLocalID, mutations) in forward {
            for mutation in mutations {
                let mirrored = PendingRelationMutation(
                    operation: mutation.operation, kind: Self.inverseKind(mutation.kind),
                    otherTaskLocalID: ownerLocalID,
                )
                result[mutation.otherTaskLocalID, default: []].append(mirrored)
            }
        }
        return result
    }

    /// The relation kind the other side of a pair sees once this one is
    /// created — mirrors `SyncEngine.inverseKind(_:)` (identical mapping,
    /// duplicated rather than shared since each lives on its own private
    /// type).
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

    /// Target ids to hide from a read — a delete the user asked for stays
    /// hidden whether it's still pending its first attempt or failed and
    /// waiting to be retried; either way it's not coming back.
    static func pendingDeleteTargetLocalIDs(accountID: UUID, db: Database) throws -> Set<UUID> {
        try Set(
            MutationQueueRecord.fetchAll(db)
                .filter {
                    $0.accountID == accountID && $0.entityType == .task && $0.operation == .delete
                }
                .map(\.targetLocalID),
        )
    }

    private static func findRow(matching id: EntityID, in rows: [TaskRecord]) -> TaskRecord? {
        switch id {
        case let .local(localID): rows.first { $0.localID == localID }
        case let .remote(remoteID): rows.first { $0.remoteID == remoteID }
        }
    }

    /// Resolves the task's project reference to a local id — the same
    /// `.local`/`.remote` switch `OfflineProjectRepository.resolveLocalID`
    /// uses for a sub-project's parent, just reading `project` rows instead
    /// of this actor's own table. `nil` means the project genuinely isn't
    /// known locally yet (a real ordering bug upstream, since a task's
    /// project is never optional), not just "not synced" — `.local` is
    /// checked against real rows too, not trusted blindly.
    private static func resolveProjectLocalID(matching id: EntityID, in projectRows: [ProjectRecord]) -> UUID? {
        switch id {
        case let .local(localID): projectRows.contains { $0.localID == localID } ? localID : nil
        case let .remote(remoteID): projectRows.first { $0.remoteID == remoteID }?.localID
        }
    }

    static func task(from row: TaskRecord, context: TaskAssemblyContext) -> VikunjaTask {
        let projectID = context.projectsByLocalID[row.projectLocalID]?.remoteID.map(EntityID.remote)
            ?? .local(row.projectLocalID)
        var labels = row.labelRemoteIDs
            .split(separator: ",")
            .compactMap { Int($0) }
            .compactMap { remoteID -> Label? in
                guard let labelRow = context.labelsByRemoteID[remoteID] else { return nil }
                return Label(id: .remote(remoteID), title: labelRow.title, hexColor: labelRow.hexColor)
            }
        for mutation in context.pendingLabelMutations[row.localID] ?? [] {
            guard let labelRow = context.labelsByLocalID[mutation.labelLocalID] else { continue }
            let labelID = labelRow.remoteID.map(EntityID.remote) ?? .local(labelRow.localID)
            switch mutation.operation {
            case .addLabel:
                if !labels.contains(where: { $0.id == labelID }) {
                    labels.append(Label(id: labelID, title: labelRow.title, hexColor: labelRow.hexColor))
                }
            case .removeLabel:
                labels.removeAll { $0.id == labelID }
            case .create, .update, .delete, .addRelation, .removeRelation, .moveBucket, .setTaskPosition,
                 .setCompletion, .setDueDate:
                break
            }
        }
        var relationsByKind = Self.confirmedRelationsByKind(for: row.localID, context: context)
        Self.applyPendingRelationMutations(
            to: &relationsByKind, mutations: context.pendingRelationMutations[row.localID] ?? [], context: context,
        )
        Self.applyPendingRelationMutations(
            to: &relationsByKind, mutations: context.pendingMirrorRelationMutations[row.localID] ?? [],
            context: context,
        )
        relationsByKind = relationsByKind.mapValues { relations in
            relations.filter { !context.hiddenRelationTaskIDs.contains($0.id) }
        }.filter { !$0.value.isEmpty }
        return VikunjaTask(
            id: row.remoteID.map(EntityID.remote) ?? .local(row.localID),
            title: row.title,
            description: row.description,
            isDone: row.isDone,
            dueDate: row.dueDate,
            priority: VikunjaTask.Priority(rawValue: row.priority) ?? .unset,
            projectID: projectID,
            labels: labels,
            subtasks: relationsByKind[.subtask] ?? [],
            dependsOn: relationsByKind[.blocked] ?? [],
            blocks: relationsByKind[.blocking] ?? [],
            otherRelations: relationsByKind.filter { ![.subtask, .blocked, .blocking].contains($0.key) },
            reminders: context.remindersByTaskLocalID[row.localID] ?? [],
            updated: row.serverUpdatedAt,
            identifier: row.identifier,
        )
    }

    /// This task's confirmed relations, using current local task fields
    /// when available, grouped by kind the way `VikunjaTask.subtasks`/`dependsOn`/
    /// `blocks`/`otherRelations` split them (mirrors `TaskMapper`'s own
    /// network-side grouping).
    private static func confirmedRelationsByKind(
        for taskLocalID: UUID, context: TaskAssemblyContext,
    ) -> [RelationKind: [TaskRelation]] {
        var result: [RelationKind: [TaskRelation]] = [:]
        for relationRow in context.relationsByTaskLocalID[taskLocalID] ?? [] {
            // Relation rows are snapshots from the last sync. Prefer the task's
            // current local state, including edits still waiting in the queue.
            // Keep the snapshot as a fallback for tasks not available locally.
            let otherTask = context.tasksByRemoteID[relationRow.otherTaskRemoteID]
            let projectID = otherTask.map { task in
                context.projectsByLocalID[task.projectLocalID]?.remoteID.map(EntityID.remote)
                    ?? .local(task.projectLocalID)
            } ?? .remote(relationRow.otherProjectRemoteID)
            let relation = TaskRelation(
                id: .remote(relationRow.otherTaskRemoteID),
                title: otherTask?.title ?? relationRow.title,
                isDone: otherTask?.isDone ?? relationRow.isDone,
                projectID: projectID,
            )
            result[relationRow.kind, default: []].append(relation)
        }
        return result
    }

    /// Overlays `mutations` (either `context.pendingRelationMutations[id]`,
    /// this task's own queued relation ops, or
    /// `context.pendingMirrorRelationMutations[id]`, the other side of
    /// someone else's) onto `relationsByKind` - same reasoning as
    /// `task(from:context:)`'s label overlay: a relation between two tasks
    /// that are still entirely local (neither side has a remote id) must
    /// show up immediately, on *both* tasks' own screens, rather than only
    /// once both sides have synced and the drain has run.
    private static func applyPendingRelationMutations(
        to relationsByKind: inout [RelationKind: [TaskRelation]],
        mutations: [PendingRelationMutation],
        context: TaskAssemblyContext,
    ) {
        for mutation in mutations {
            guard let otherTaskRow = context.tasksByLocalID[mutation.otherTaskLocalID] else { continue }
            let otherID = otherTaskRow.remoteID.map(EntityID.remote) ?? .local(otherTaskRow.localID)
            let otherProjectID = context.projectsByLocalID[otherTaskRow.projectLocalID]?.remoteID.map(EntityID.remote)
                ?? .local(otherTaskRow.projectLocalID)
            let relation = TaskRelation(
                id: otherID, title: otherTaskRow.title, isDone: otherTaskRow.isDone, projectID: otherProjectID,
            )
            switch mutation.operation {
            case .addRelation:
                var relations = relationsByKind[mutation.kind] ?? []
                if !relations.contains(where: { $0.id == otherID }) {
                    relations.append(relation)
                }
                relationsByKind[mutation.kind] = relations
            case .removeRelation:
                relationsByKind[mutation.kind]?.removeAll { $0.id == otherID }
            case .create, .update, .delete, .addLabel, .removeLabel, .moveBucket, .setTaskPosition,
                 .setCompletion, .setDueDate:
                break
            }
        }
    }

    /// Replaces an existing pending (or failed and still retryable) mutation
    /// of the same `operation` against `targetLocalID` in place — see
    /// `OfflineProjectRepository.enqueueOrCoalesce`'s doc comment for the
    /// full rationale (identical reasoning, one per entity).
    private struct EnqueueContext {
        let operation: MutationOperation
        let targetLocalID: UUID
        let accountID: UUID
        let payload: any Encodable
        let baseUpdatedAt: Date?
    }

    private static func enqueueOrCoalesce(context: EnqueueContext, db: Database) throws {
        var encoded = try Self.encode(context.payload)
        // A conflicted update keeps the person's unresolved values until they
        // resolve it. A newer edit is made against the server version and
        // queues separately, so coalescing must not overwrite that conflict.
        let existing = try MutationQueueRecord.fetchAll(db).first {
            $0.accountID == context.accountID && $0.entityType == .task && $0.targetLocalID == context.targetLocalID
                && ($0.status == .pending || $0.status == .failed
                    || (context.operation == .create && $0.status == .inFlight)) && $0.operation == context.operation
                && !(context.operation == .update && $0.needsConflictResolution)
        }
        if var existing {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let previous = try existing.payload.map {
                try decoder.decode(TaskCreateOrUpdatePayload.self, from: Data($0.utf8))
            }
            let kanbanCreate = context.operation == .create && previous?.kanbanDestination != nil
            if kanbanCreate {
                var updated = try decoder.decode(TaskCreateOrUpdatePayload.self, from: Data(encoded.utf8))
                updated.kanbanDestination = previous?.kanbanDestination
                updated.kanbanCreatedOnline = previous?.kanbanCreatedOnline
                encoded = try Self.encode(updated)
            }
            existing.payload = encoded
            if !kanbanCreate || (existing.status != .inFlight && !existing.needsConflictResolution) {
                existing.status = .pending
                existing.needsConflictResolution = false
                existing.lastError = nil
                existing.failureDetails = nil
                existing.retryCount = 0
            }
            existing.baseUpdatedAt = context.baseUpdatedAt
            try existing.update(db)
        } else {
            var item = MutationQueueRecord(
                id: nil,
                accountID: context.accountID,
                entityType: .task,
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

extension OfflineTaskRepository: TaskDescriptionDraftRepositoryProtocol {
    public func descriptionDraft(for taskID: EntityID) async throws -> TaskDescriptionDraft? {
        try await localStore.read { db in
            let row = try Self.taskForDescriptionDraft(taskID, accountID: self.accountID, db: db)
            return try TaskDescriptionDraftRecord.find(for: row, db: db)?.draft
        }
    }

    public func replaceDescriptionDraft(
        _ draft: TaskDescriptionDraft?, previousRevision: UUID?, for taskID: EntityID,
    ) async throws {
        try await localStore.write { db in
            let row = try Self.taskForDescriptionDraft(taskID, accountID: self.accountID, db: db)
            let stored = try TaskDescriptionDraftRecord.find(for: row, db: db)
            guard stored?.revision == previousRevision else { throw TaskDescriptionDraftError.draftChanged }
            if let draft {
                try TaskDescriptionDraftRecord(task: row, draft: draft).save(db)
            } else if let stored {
                try stored.delete(db)
            }
        }
    }

    public func saveDescriptionDraft(
        _ draft: TaskDescriptionDraft, replacing originalHTML: String?, for taskID: EntityID,
    ) async throws -> VikunjaTask {
        let updated = try await localStore.write { db in
            var row = try Self.taskForDescriptionDraft(taskID, accountID: self.accountID, db: db)
            guard let stored = try TaskDescriptionDraftRecord.find(for: row, db: db), stored.draft == draft else {
                throw TaskDescriptionDraftError.draftChanged
            }
            let currentHTML = TaskDescriptionDraft.canonicalHTML(row.description)
            if currentHTML != TaskDescriptionDraft.canonicalHTML(draft.html) {
                guard currentHTML == TaskDescriptionDraft.canonicalHTML(originalHTML) else {
                    throw TaskDescriptionDraftError.descriptionChanged(currentHTML: row.description)
                }
                let baseline = try TaskEditBaseline.capture(row, db: db)
                let previous = try TaskEditableFields.cached(row, db: db)
                let reminders = try TaskReminderRecord.reminders(for: row.localID, accountID: row.accountID, db: db)
                row.description = draft.html
                try row.update(db)
                try Self.enqueueTaskEdit(
                    row, baseline: baseline, previous: previous, reminders: reminders, db: db,
                )
            }
            try stored.delete(db)
            let context = try Self.makeAssemblyContext(accountID: row.accountID, db: db)
            return Self.task(from: row, context: context)
        }
        await triggerDrainIfOnline()
        return await (try? readTask(id: updated.id)) ?? updated
    }

    private static func taskForDescriptionDraft(_ id: EntityID, accountID: UUID, db: Database) throws -> TaskRecord {
        let tasks = TaskRecord.filter(Column("accountID") == accountID)
        let row: TaskRecord? = switch id {
        case let .local(id): try tasks.filter(Column("localID") == id).fetchOne(db)
        case let .remote(id): try tasks.filter(Column("remoteID") == id).fetchOne(db)
        }
        guard let row else { throw VikunjaError.notFound }
        let deletion = try MutationQueueRecord.filter(Column("accountID") == accountID)
            .filter(Column("entityType") == MutationEntityType.task.rawValue)
            .filter(Column("targetLocalID") == row.localID)
            .filter(Column("operation") == MutationOperation.delete.rawValue)
            .fetchOne(db)
        guard deletion == nil else { throw VikunjaError.notFound }
        return row
    }
}

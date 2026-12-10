import Foundation
import GRDB
import VikunjaCore

extension SyncEngine {
    /// Merge online-only board results into canonical tasks without replacing pending local intent.
    /// Board membership stays in the adapter until cross-project boards gain durable storage.
    static func cacheOnlineBoardTasks(_ tasks: [VikunjaTask], accountID: UUID, db: Database) throws {
        let rows = try TaskRecord.filter(Column("accountID") == accountID).fetchAll(db)
        let projects = try ProjectRecord.filter(Column("accountID") == accountID).fetchAll(db)
        let queue = try MutationQueueRecord.filter(Column("accountID") == accountID)
            .filter(Column("entityType") == MutationEntityType.task.rawValue).fetchAll(db)
        let protected = Set(queue.map(\.targetLocalID))
        // A queued delete can have already removed its canonical row. Do not resurrect it.
        let deleted = try pendingDeleteRemoteIDs(accountID: accountID, entityType: .task, db: db)
        let incoming = tasks.filter { !deleted.contains($0.id.remoteValue ?? 0) }
        try upsertTaskRows(
            for: incoming, accountID: accountID,
            localIDByRemoteID: reserveTaskLocalIDs(for: incoming, existing: rows),
            projectLocalIDByRemoteID: Dictionary(uniqueKeysWithValues: projects.compactMap { row in
                row.remoteID.map { ($0, row.localID) }
            }), protectedLocalIDs: protected, db: db,
        )
    }

    func refreshKanban(projectID: EntityID, viewID: Int?) async throws {
        guard let catalog = try await pullKanbanCatalog(projectID: projectID) else { return }
        guard let view = catalog.first(where: { $0.id == viewID }) ?? catalog.first else { return }
        do {
            try await pullKanban(projectID: projectID, viewID: view.id)
        } catch VikunjaError.notFound {
            guard let updated = try await pullKanbanCatalog(projectID: projectID),
                  !updated.contains(where: { $0.id == view.id }) else { throw VikunjaError.notFound }
            if let fallback = updated.first {
                try await pullKanban(projectID: projectID, viewID: fallback.id)
            }
        }
    }

    /// A complete list is authoritative. Keep queued intent even when its view disappears.
    func pullKanbanCatalog(projectID: EntityID) async throws -> [KanbanViewSummary]? {
        guard let bucketRepository, await capabilityProvider.supports(.apiV2) else { return nil }
        let project = try await kanbanProject(id: projectID)
        guard let remoteID = project.remoteID, remoteID > 0 else { throw VikunjaError.notFound }
        let views = try await bucketRepository.fetchKanbanViews(projectID: remoteID)
        try await localStore.write { db in
            guard let current = try ProjectRecord.fetchOne(db, key: project.localID),
                  current.accountID == self.accountID, current.remoteID == remoteID
            else { throw VikunjaError.notFound }
            let catalog = KanbanViewCatalogRecord(
                projectLocalID: project.localID, accountID: self.accountID, views: views,
            )
            try catalog.save(db)
            try KanbanViewRecord.filter(Column("projectLocalID") == project.localID)
                .filter(!views.map(\.id).contains(Column("remoteID"))).deleteAll(db)
        }
        return views
    }

    private func kanbanProject(id: EntityID) async throws -> ProjectRecord {
        guard let project = try await localStore.read({ db in
            try ProjectRecord.filter(Column("accountID") == self.accountID).fetchAll(db).first {
                id == .local($0.localID) || $0.remoteID.map(EntityID.remote) == id
            }
        }) else { throw VikunjaError.notFound }
        return project
    }

    /// Explicit demand-load. A failed download never enters the database transaction.
    public func pullKanban(projectID: EntityID, viewID: Int? = nil) async throws {
        guard let bucketRepository, await capabilityProvider.supports(.apiV2) else { return }
        let project = try await kanbanProject(id: projectID)
        guard let remoteID = project.remoteID, remoteID > 0 else { throw VikunjaError.notFound }
        let readState = try await localStore.read { db in
            try KanbanReadState(accountID: self.accountID, projectID: project.localID, db: db)
        }
        let download = try await bucketRepository.downloadBoard(projectID: remoteID, viewID: viewID)
        guard viewID == nil || download.viewID == viewID else {
            throw VikunjaError.decoding("Mismatched Kanban view")
        }
        try await localStore.write { db in
            // The project may have disappeared while the network request was running.
            guard let current = try ProjectRecord.fetchOne(db, key: project.localID),
                  current.accountID == self.accountID, current.remoteID == remoteID
            else { throw VikunjaError.notFound }
            guard try readState == KanbanReadState(accountID: self.accountID, projectID: project.localID, db: db)
            else { throw VikunjaError.decoding("Kanban changed during download") }
            try self.storeKanban(download, project: current, db: db)
        }
    }

    func refreshAutomaticKanbanMembership() async throws {
        let views = try await localStore.read { db in
            try KanbanViewRecord.filter(Column("accountID") == self.accountID)
                .filter(Column("needsMembershipRefresh") == true)
                .order(Column("projectLocalID"), Column("remoteID")).fetchAll(db)
        }
        for view in views {
            try Task.checkCancellation()
            let projectID = EntityID.local(view.projectLocalID)
            do {
                try await pullKanban(projectID: projectID, viewID: view.remoteID)
            } catch VikunjaError.notFound {
                // Let an authoritative catalog remove views deleted on the server.
                do { _ = try await pullKanbanCatalog(projectID: projectID) } catch {
                    try checkSyncInterruption(error)
                }
            } catch {
                // An auxiliary pull cannot fail an acknowledged task write.
                // Leave the view marked for the next account pass.
                try checkSyncInterruption(error)
            }
        }
    }

    nonisolated func storeKanban(_ download: KanbanDownload, project: ProjectRecord, db: Database) throws {
        let queue = try MutationQueueRecord.filter(Column("accountID") == accountID).fetchAll(db)
        let protected = Set(queue.filter { $0.entityType == .task }.map(\.targetLocalID))
        let deleted = Set(queue.filter { $0.entityType == .task && $0.operation == .delete }.map(\.targetLocalID))
        let rows = try TaskRecord.filter(Column("accountID") == accountID).fetchAll(db)
        let identities = try Self.upsertKanbanTasks(
            download, project: project, rows: rows, intent: (protected, deleted), db: db,
        )
        var view = try KanbanViewRecord.filter(Column("accountID") == accountID)
            .filter(Column("projectLocalID") == project.localID)
            .filter(Column("remoteID") == download.viewID).fetchOne(db)
            ?? KanbanViewRecord(
                localID: UUID(),
                accountID: accountID,
                projectLocalID: project.localID,
                remoteID: download.viewID,
                mode: download.mode,
                filterQuery: download.filterQuery,
            )
        view.mode = download.mode
        view.filterQuery = download.filterQuery
        view.defaultBucketID = download.defaultBucketID
        view.doneBucketID = download.doneBucketID
        view.lastCompletePullAt = Date()
        view.needsMembershipRefresh = false
        if download.mode == "filter" {
            view.automaticMembership = Dictionary(uniqueKeysWithValues: download.buckets.map { bucket in
                let orderedIDs = bucket.tasks.compactMap { $0.id.remoteValue.flatMap { identities[$0] } }
                return (bucket.id, orderedIDs)
            })
            try Self.storeAutomaticKanbanBuckets(download.buckets, view: view, db: db)
            return
        }
        view.automaticMembership = nil
        try view.save(db)
        try Self.storeManualKanbanAssignments(
            download, view: view, identities: identities, intent: (protected, deleted), db: db,
        )
    }

    private static func storeManualKanbanAssignments(
        _ download: KanbanDownload, view: KanbanViewRecord, identities: [Int: UUID],
        intent: (protected: Set<UUID>, deleted: Set<UUID>), db: Database,
    ) throws {
        let assignments = try KanbanAssignmentRecord.filter(Column("viewLocalID") == view.localID).fetchAll(db)
        let cachedPositions = Dictionary(uniqueKeysWithValues: assignments.map { ($0.taskLocalID, $0.position) })
        let preserved = assignments.filter {
            intent.protected.contains($0.taskLocalID) && !intent.deleted.contains($0.taskLocalID)
        }
        try KanbanAssignmentRecord.filter(Column("viewLocalID") == view.localID)
            .filter(!preserved.map(\.taskLocalID).contains(Column("taskLocalID"))).deleteAll(db)
        var keptBucketIDs = Set(preserved.map(\.bucketLocalID))
        for (index, bucket) in download.buckets.enumerated() {
            let row = try saveKanbanBucket(bucket, position: index, view: view, db: db)
            keptBucketIDs.insert(row.localID)
            for (position, task) in bucket.tasks.enumerated() {
                guard let id = task.id.remoteValue, let localID = identities[id],
                      !preserved.contains(where: { $0.taskLocalID == localID }),
                      let canonical = try TaskRecord.fetchOne(db, key: localID),
                      canonical.projectLocalID == view.projectLocalID
                else { continue }
                try KanbanAssignmentRecord(
                    accountID: view.accountID,
                    projectLocalID: view.projectLocalID,
                    viewLocalID: view.localID,
                    bucketLocalID: row.localID,
                    taskLocalID: localID,
                    position: download.taskPositions[id] ?? cachedPositions[localID] ?? Double(position),
                ).insert(db)
            }
        }
        try KanbanBucketRecord.filter(Column("viewLocalID") == view.localID)
            .filter(!keptBucketIDs.contains(Column("localID"))).deleteAll(db)
        try KanbanPositionLocalMutations.reapply(view: view, db: db)
        for assignment in preserved {
            let bucket = try KanbanBucketRecord.fetchOne(db, key: assignment.bucketLocalID)
            guard download.buckets.contains(where: { $0.id == bucket?.remoteID }) else {
                // Abort this transaction, retaining the last complete board and pending work.
                throw VikunjaError.notFound
            }
        }
    }

    private static func upsertKanbanTasks(
        _ download: KanbanDownload, project: ProjectRecord, rows: [TaskRecord],
        intent: (protected: Set<UUID>, deleted: Set<UUID>), db: Database,
    ) throws -> [Int: UUID] {
        guard let remoteProjectID = project.remoteID else { throw VikunjaError.notFound }
        let tasks = download.buckets.flatMap(\.tasks)
        let automatic = download.mode == "filter"
        let validMembership = automatic
            ? download.buckets.allSatisfy { Set($0.tasks.map(\.id)).count == $0.tasks.count }
            : Set(tasks.map(\.id)).count == tasks.count
        guard Set(download.buckets.map(\.id)).count == download.buckets.count, validMembership,
              tasks.allSatisfy({ $0.id.remoteValue != nil && $0.projectID == .remote(remoteProjectID) })
        else { throw VikunjaError.decoding("Invalid Kanban snapshot identity") }
        var canonicalTasks = tasks
        if automatic {
            var byID: [EntityID: VikunjaTask] = [:]
            for task in tasks {
                if let existing = byID[task.id],
                   (existing.updated ?? .distantPast) >= (task.updated ?? .distantPast) {
                    continue
                }
                byID[task.id] = task
            }
            canonicalTasks = Array(byID.values)
        }
        let deletedRemoteIDs = automatic
            ? try pendingDeleteRemoteIDs(accountID: project.accountID, entityType: .task, db: db) : []
        let identities = reserveTaskLocalIDs(for: canonicalTasks, existing: rows).filter {
            !deletedRemoteIDs.contains($0.key) && !intent.deleted.contains($0.value)
        }
        try Self.upsertTaskRows(
            for: canonicalTasks,
            accountID: project.accountID, localIDByRemoteID: identities,
            projectLocalIDByRemoteID: [remoteProjectID: project.localID], protectedLocalIDs: intent.protected, db: db,
        )
        return identities
    }

    private static func storeAutomaticKanbanBuckets(
        _ buckets: [KanbanBucket], view: KanbanViewRecord, db: Database,
    ) throws {
        try view.save(db)
        try KanbanAssignmentRecord.filter(Column("viewLocalID") == view.localID).deleteAll(db)
        for (index, bucket) in buckets.enumerated() {
            _ = try saveKanbanBucket(bucket, position: index, view: view, db: db)
        }
        try KanbanBucketRecord.filter(Column("viewLocalID") == view.localID)
            .filter(!buckets.map(\.id).contains(Column("remoteID"))).deleteAll(db)
    }

    private static func saveKanbanBucket(
        _ bucket: KanbanBucket, position: Int, view: KanbanViewRecord, db: Database,
    ) throws -> KanbanBucketRecord {
        var row = try KanbanBucketRecord.filter(Column("viewLocalID") == view.localID)
            .filter(Column("remoteID") == bucket.id).fetchOne(db)
            ?? KanbanBucketRecord(
                localID: UUID(), accountID: view.accountID, projectLocalID: view.projectLocalID,
                viewLocalID: view.localID, remoteID: bucket.id, title: bucket.title,
                position: Double(position), limit: bucket.limit, serverCount: bucket.tasks.count,
            )
        row.title = bucket.title
        row.position = Double(position)
        row.limit = bucket.limit
        row.serverCount = bucket.tasks.count
        try row.save(db)
        return row
    }
}

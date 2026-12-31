import Foundation
import GRDB
import VikunjaCore

private struct MissingTrashRepository: Error {}

extension SyncEngine {
    /// Whether work queued before a deletion should reach the server first, so
    /// it's still there if the item is restored later. Without a trash there
    /// is nothing to restore, and that work is dropped with the item.
    func uploadsWorkBeforeDeleting() async -> Bool {
        await capabilityProvider.supports(.trash)
    }

    func isHeldByTrash(_ item: MutationQueueRecord, uploadsBeforeDeleting: Bool) async throws -> Bool {
        try await localStore.read { db in
            try TrashHolds(
                accountID: self.accountID, includingUnsentDeletions: !uploadsBeforeDeleting, db: db,
            ).holds(item, db: db)
        }
    }

    func claimDeletion(_ item: MutationQueueRecord) async throws -> MutationQueueRecord? {
        try await localStore.write { db in try TrashQueue.claimDeletion(item, db: db) }
    }

    func drainTaskRestore(_ item: MutationQueueRecord) async throws -> DrainOutcome {
        let remoteID = try restoredRemoteID(item)
        guard let trashRepository else { throw MissingTrashRepository() }
        do {
            try await trashRepository.restoreTask(id: .remote(remoteID))
        } catch VikunjaError.notFound {
            // Gone, or never deleted in the first place. The fetch tells which.
        }
        let task: VikunjaTask
        do {
            task = try await taskRepository.fetchTask(id: .remote(remoteID))
        } catch VikunjaError.notFound {
            try await dropTaskRestore(item, remoteID: remoteID)
            return .skipped
        }
        try await localStore.write { db in
            guard try TrashQueue.isCurrent(item, db: db) else { return }
            try item.delete(db)
            let localID = try TaskRecord.filter(Column("accountID") == self.accountID)
                .filter(Column("remoteID") == remoteID).fetchOne(db)?.localID ?? item.targetLocalID
            let projects = try ProjectRecord.filter(Column("accountID") == self.accountID).fetchAll(db)
            let projectLocalIDs = Dictionary(
                projects.compactMap { project in project.remoteID.map { ($0, project.localID) } },
                uniquingKeysWith: { first, _ in first },
            )
            // Edits still queued for the task keep their local values.
            try Self.upsertTaskRows(
                for: [task], accountID: self.accountID, localIDByRemoteID: [remoteID: localID],
                projectLocalIDByRemoteID: projectLocalIDs,
                protectedLocalIDs: Self.queuedTargetLocalIDs(
                    accountID: self.accountID, entityType: .task, db: db,
                ),
                db: db,
            )
            if let projectID = task.projectID.remoteValue.flatMap({ projectLocalIDs[$0] }) {
                try KanbanViewRecord.markAutomaticMembershipForRefresh(
                    accountID: self.accountID, projectIDs: [projectID], db: db,
                )
            }
        }
        return .pushed
    }

    /// The caller pulls projects afterwards: the server also brought back the
    /// project's sub-projects.
    func drainProjectRestore(_ item: MutationQueueRecord) async throws -> DrainOutcome {
        let remoteID = try restoredRemoteID(item)
        guard let trashRepository else { throw MissingTrashRepository() }
        do {
            try await trashRepository.restoreProject(id: .remote(remoteID))
        } catch VikunjaError.notFound {
            // Gone, or never deleted in the first place. The fetch tells which.
        }
        do {
            _ = try await projectRepository.fetchProject(id: .remote(remoteID))
        } catch VikunjaError.notFound {
            try await localStore.write { db in
                guard try TrashQueue.isCurrent(item, db: db) else { return }
                try ProjectSubtree.remove(rootID: item.targetLocalID, accountID: self.accountID, db: db)
                try item.delete(db)
            }
            return .skipped
        }
        try await localStore.write { db in
            guard try TrashQueue.isCurrent(item, db: db) else { return }
            try item.delete(db)
        }
        return .pushed
    }

    /// The server no longer has the task, so retrying can't help. Edits still
    /// queued for it stay recoverable, like for any other task that is gone.
    private func dropTaskRestore(_ item: MutationQueueRecord, remoteID: Int) async throws {
        let dropped = try await localStore.write { db -> Bool in
            guard try TrashQueue.isCurrent(item, db: db) else { return false }
            try item.delete(db)
            return true
        }
        if dropped {
            try await retainUnavailableTask(localID: item.targetLocalID, remoteID: remoteID)
        }
    }

    private func restoredRemoteID(_ item: MutationQueueRecord) throws -> Int {
        guard let payload: TrashablePayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        return payload.remoteID
    }
}

import Foundation
import GRDB
import VikunjaCore

public extension SyncEngine {
    /// Saved-filter queries are part of the offline snapshot, not a hidden
    /// network side effect of reading a filter's detail.
    func pullFilterQueries() async throws {
        guard let filterRepository else { return }
        let filters = try await localStore.read { db in
            try SavedFilterRecord.fetchAll(db).filter { $0.accountID == self.accountID }
        }
        var firstError: (any Error)?
        for filter in filters {
            do {
                let detail = try await filterRepository.fetchFilter(id: filter.remoteID)
                try await localStore.write { db in
                    guard var current = try SavedFilterRecord.fetchOne(db, key: filter.projectLocalID) else { return }
                    try current.storeQuery(detail.query, pulledAt: Date(), db: db)
                }
            } catch {
                try checkSyncInterruption(error)
                firstError = firstError ?? error
            }
        }
        if let firstError {
            throw firstError
        }
    }

    // MARK: - Draining saved-filter mutations

    /// Saved filters use `/filters` for writes but share their local
    /// presentation row with the `/projects` pseudo-project. A delete keeps
    /// that row (hidden by `OfflineProjectRepository`) until the server has
    /// confirmed it, so a failed request remains retryable and inspectable.
    func drainFilterMutations() async throws {
        guard let filterRepository else { return }
        let items = try await localStore.read { db in
            try MutationQueueRecord.fetchAll(db)
                .filter {
                    $0.accountID == self.accountID && $0.entityType == .filter
                        && ($0.status == .pending || $0.status == .failed)
                        && !$0.needsConflictResolution
                }
                .sorted { $0.createdAt < $1.createdAt }
        }

        for item in items {
            try Task.checkCancellation()
            do {
                switch item.operation {
                case .update:
                    guard let payload: FilterRenamePayload = try decodePayload(item.payload) else {
                        throw DrainError.invalidPayload
                    }
                    _ = try await filterRepository.renameFilter(id: payload.remoteID, title: payload.title)
                    try await localStore.write { db in
                        guard let currentItem = try MutationQueueRecord.fetchOne(db, key: item.id),
                              currentItem.payload == item.payload
                        else { return }
                        if var project = try ProjectRecord.fetchOne(db, key: item.targetLocalID) {
                            project.title = payload.title
                            try project.save(db)
                        }
                        try item.delete(db)
                    }
                case .delete:
                    guard let payload: FilterDeletePayload = try decodePayload(item.payload) else {
                        throw DrainError.invalidPayload
                    }
                    try await filterRepository.deleteFilter(id: payload.remoteID)
                    try await localStore.write { db in
                        guard let currentItem = try MutationQueueRecord.fetchOne(db, key: item.id),
                              currentItem.payload == item.payload
                        else { return }
                        if let project = try ProjectRecord.fetchOne(db, key: item.targetLocalID) {
                            try project.delete(db)
                        }
                        try item.delete(db)
                    }
                case .create, .restore, .addLabel, .removeLabel, .addRelation, .removeRelation, .moveBucket,
                     .setTaskPosition, .setCompletion, .setDueDate:
                    throw DrainError.invalidPayload
                }
            } catch {
                try await markFilterMutationFailed(item, error: error)
            }
        }
    }

    /// A user can replace an in-flight rename with a newer title or a delete
    /// while its request is suspended. Only mark the exact queued snapshot
    /// that failed; otherwise an old response could fail or delete newer work.
    private func markFilterMutationFailed(_ item: MutationQueueRecord, error: Error) async throws {
        try checkSyncInterruption(error)
        // Losing connectivity does not invalidate queued intent or erase a prior server failure.
        guard (error as? VikunjaError) != .offline else { throw error }
        try? await localStore.write { db in
            guard var currentItem = try MutationQueueRecord.fetchOne(db, key: item.id),
                  currentItem.entityType == .filter,
                  currentItem.targetLocalID == item.targetLocalID,
                  currentItem.operation == item.operation,
                  currentItem.payload == item.payload
            else { return }
            currentItem.retryCount += 1
            currentItem.recordFailure(error)
            currentItem.status = .failed
            try currentItem.update(db)
        }
    }
}

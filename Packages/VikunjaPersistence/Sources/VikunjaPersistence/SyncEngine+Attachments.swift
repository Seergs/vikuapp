import Foundation
import GRDB
import VikunjaCore

extension SyncEngine {
    /// Each task's attachment catalog revision, read before a task pull sends
    /// its requests. `CachedTaskAttachmentRepository` changes the revision
    /// whenever it starts a request or confirms an upload or deletion.
    func attachmentCatalogRevisions() async throws -> [UUID: UUID] {
        try await localStore.read { db in
            let catalogs = try TaskAttachmentCatalogRecord
                .filter(Column("accountID") == self.accountID)
                .fetchAll(db)
            return Dictionary(catalogs.map { ($0.taskLocalID, $0.revision) }) { first, _ in first }
        }
    }

    /// Caches the attachment lists a task listing reported, so a task opened
    /// offline shows the attachments known at the last sync.
    ///
    /// Task listings report `null` for a task without attachments, so a
    /// missing list is stored as empty. A catalog whose revision changed
    /// since `revisionsBeforePull` is left alone: the task detail requested
    /// it, or confirmed an upload or deletion, after this pull's requests
    /// were sent, so its data is newer than the listing's.
    nonisolated func replacePulledAttachments(
        for remoteTasks: [VikunjaTask],
        localIDByRemoteID: [Int: UUID],
        revisionsBeforePull: [UUID: UUID],
        pulledAt: Date,
        db: Database,
    ) throws {
        let accountID = accountID
        var handled: Set<UUID> = []
        for task in remoteTasks {
            guard let remoteID = task.id.remoteValue, let taskLocalID = localIDByRemoteID[remoteID],
                  handled.insert(taskLocalID).inserted,
                  try TaskRecord.exists(db, key: taskLocalID) else { continue }
            let catalog = try TaskAttachmentCatalogRecord
                .filter(Column("accountID") == accountID && Column("taskLocalID") == taskLocalID)
                .fetchOne(db)
            guard catalog?.revision == revisionsBeforePull[taskLocalID] else { continue }
            try TaskAttachmentRecord.replaceAll(
                task.attachments ?? [], accountID: accountID, taskLocalID: taskLocalID, db: db,
            )
            try TaskAttachmentCatalogRecord(
                accountID: accountID,
                taskLocalID: taskLocalID,
                revision: catalog?.revision ?? UUID(),
                lastSuccessfulDownloadAt: pulledAt,
            ).save(db)
        }
    }
}

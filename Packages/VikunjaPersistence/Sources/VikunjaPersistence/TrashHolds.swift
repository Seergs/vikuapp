import Foundation
import GRDB
import VikunjaCore

/// Queued work that has to wait for a deletion or a restore.
///
/// An edit can't be uploaded to something in the server's trash: the server
/// answers as if it didn't exist, and the edit would be retired as orphaned.
/// So work waits while its task or project is being restored, or once its
/// deletion was sent. It either uploads after the restore or goes away when
/// the deletion is confirmed.
struct TrashHolds {
    private var taskIDs: Set<UUID> = []
    private var deletedTaskIDs: Set<UUID> = []
    /// Includes every descendant.
    private(set) var projectIDs: Set<UUID> = []

    private struct CommentTarget: Decodable {
        let taskLocalID: UUID
    }

    /// `includingUnsentDeletions` is for servers without a trash: work on
    /// something about to be deleted for good isn't worth uploading.
    init(accountID: UUID, includingUnsentDeletions: Bool = false, db: Database) throws {
        let items = try MutationQueueRecord.filter(Column("accountID") == accountID)
            .filter([MutationOperation.delete.rawValue, MutationOperation.restore.rawValue]
                .contains(Column("operation")))
            .fetchAll(db)
        var projectRoots: Set<UUID> = []
        for item in items where item.entityType == .task || item.entityType == .project {
            if item.entityType == .task, item.operation == .delete {
                deletedTaskIDs.insert(item.targetLocalID)
            }
            let sent = try SyncEngine.decode(TrashablePayload.self, from: item.payload)?.isSent == true
            guard item.operation == .restore || sent || includingUnsentDeletions else { continue }
            if item.entityType == .task {
                taskIDs.insert(item.targetLocalID)
            } else {
                projectRoots.insert(item.targetLocalID)
            }
        }
        guard !projectRoots.isEmpty else { return }
        let rows = try ProjectRecord.filter(Column("accountID") == accountID).fetchAll(db)
        self.projectIDs = ProjectSubtree.localIDs(rootIDs: projectRoots, rows: rows)
    }

    func holds(_ item: MutationQueueRecord, db: Database) throws -> Bool {
        if item.operation == .moveBucket, deletedTaskIDs.contains(item.targetLocalID) {
            // A restored task goes to its default column, so moving it first
            // is pointless. The move stays queued in case it's undone.
            return true
        }
        guard !taskIDs.isEmpty || !projectIDs.isEmpty else { return false }
        let settlesTrash = item.operation == .delete || item.operation == .restore
        switch item.entityType {
        case .project:
            guard settlesTrash else { return projectIDs.contains(item.targetLocalID) }
            // Its own entry is what put it here; only an ancestor holds it.
            let parent = try ProjectRecord.fetchOne(db, key: item.targetLocalID)?.parentProjectLocalID
            return parent.map(projectIDs.contains) ?? false
        case .task:
            return try (!settlesTrash && taskIDs.contains(item.targetLocalID))
                || isInHeldProject(taskLocalID: item.targetLocalID, db: db)
        case .comment:
            guard let taskID = try Self.taskLocalID(ofComment: item) else { return false }
            return try taskIDs.contains(taskID) || isInHeldProject(taskLocalID: taskID, db: db)
        case .quickAddSettings, .filter, .label:
            return false
        }
    }

    static func taskLocalID(ofComment item: MutationQueueRecord) throws -> UUID? {
        try SyncEngine.decode(CommentTarget.self, from: item.payload)?.taskLocalID
    }

    private func isInHeldProject(taskLocalID: UUID, db: Database) throws -> Bool {
        guard !projectIDs.isEmpty, let task = try TaskRecord.fetchOne(db, key: taskLocalID) else { return false }
        return projectIDs.contains(task.projectLocalID)
    }
}

import Foundation
import GRDB
import VikunjaCore

extension OfflineTaskRepository: LinkedTaskRepositoryProtocol {
    /// Reads only the linked rows, without assembling labels and relations.
    public func linkedTasks(ids: Set<Int>) async throws -> [Int: LinkedTask] {
        guard !ids.isEmpty else { return [:] }
        return try await localStore.read { db in
            let hidden = try Self.pendingDeleteTargetLocalIDs(accountID: self.accountID, db: db)
            let rows = try TaskRecord
                .filter(Column("accountID") == self.accountID)
                .filter(ids.contains(Column("remoteID")))
                .fetchAll(db)
            var tasks: [Int: LinkedTask] = [:]
            for row in rows where !hidden.contains(row.localID) {
                guard let remoteID = row.remoteID else { continue }
                let projectRemoteID = try ProjectRecord.fetchOne(db, key: row.projectLocalID)?.remoteID
                tasks[remoteID] = LinkedTask(
                    id: .remote(remoteID),
                    identifier: row.identifier,
                    title: row.title,
                    isDone: row.isDone,
                    projectID: projectRemoteID.map(EntityID.remote) ?? .local(row.projectLocalID),
                )
            }
            return tasks
        }
    }
}

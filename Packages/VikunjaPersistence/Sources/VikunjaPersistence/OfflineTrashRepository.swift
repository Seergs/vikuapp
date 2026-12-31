import Foundation
import GRDB
import VikunjaCore

public actor OfflineTrashRepository: TrashManaging {
    private let localStore: LocalStore
    private let accountID: UUID
    private let syncRequester: SyncRequesting

    public init(localStore: LocalStore, accountID: UUID, syncRequester: SyncRequesting) {
        self.localStore = localStore
        self.accountID = accountID
        self.syncRequester = syncRequester
    }

    public func deleteTask(id: EntityID) async throws -> TrashItem? {
        let remoteID = try await localStore.write { db in
            try OfflineTaskRepository.queueDeletion(id: id, accountID: self.accountID, db: db)
        }
        await syncRequester.requestSync()
        return remoteID.map(TrashItem.task)
    }

    public func deleteProject(id: EntityID) async throws -> TrashItem? {
        let remoteID = try await localStore.write { db in
            try OfflineProjectRepository.queueDeletion(id: id, accountID: self.accountID, db: db)
        }
        await syncRequester.requestSync()
        return remoteID.map(TrashItem.project)
    }

    public func restore(_ item: TrashItem) async throws {
        try await localStore.write { db in
            switch item {
            case let .task(remoteID):
                try TrashQueue.queueRestore(entityType: .task, remoteID: remoteID, accountID: self.accountID, db: db)
            case let .project(remoteID):
                try TrashQueue.queueRestore(
                    entityType: .project, remoteID: remoteID, accountID: self.accountID, db: db,
                )
            }
        }
        await syncRequester.requestSync()
    }
}

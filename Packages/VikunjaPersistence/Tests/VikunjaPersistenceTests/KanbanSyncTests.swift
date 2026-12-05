import Foundation
import Testing
import VikunjaCore
@testable import VikunjaPersistence

actor KanbanDownloadFake: BucketRepositoryProtocol {
    var result: KanbanDownload
    private var extraBoards: [Int: KanbanDownload] = [:]
    private var catalog: [KanbanViewSummary]?
    private var boardFailures: [Int: VikunjaError] = [:]
    var failure: VikunjaError?
    private(set) var calls = 0
    private(set) var requestedViews: [Int?] = []
    var delay = false
    private var beforeDownloadResponse: (@Sendable (Int?) async -> Void)?
    private(set) var creationCalls = 0
    private var acceptsCreations = false
    private var creationFailure: VikunjaError?

    func acceptCreations(failure: VikunjaError? = nil) {
        acceptsCreations = true
        creationFailure = failure
    }

    func slowDown() {
        delay = true
    }

    func beforeRespondingToDownload(_ action: @escaping @Sendable (Int?) async -> Void) {
        beforeDownloadResponse = action
    }

    init(_ result: KanbanDownload) {
        self.result = result
    }

    func set(_ result: KanbanDownload) {
        self.result = result; failure = nil
    }

    func setCatalog(_ catalog: [KanbanViewSummary], extraBoards: [KanbanDownload] = []) {
        self.catalog = catalog
        self.extraBoards = Dictionary(uniqueKeysWithValues: extraBoards.map { ($0.viewID, $0) })
    }

    func failBoard(_ viewID: Int, error: VikunjaError) {
        boardFailures[viewID] = error
    }

    func fetchKanbanViews(projectID: Int) async throws -> [KanbanViewSummary] {
        if let failure {
            throw failure
        }
        return catalog ?? [KanbanViewSummary(id: result.viewID, title: "Board")]
    }

    func fail() {
        failure = .offline
    }

    func setTaskPosition(taskID: Int, viewID: Int, position: Double) async throws -> TaskViewPosition {
        throw VikunjaError.notFound
    }

    func downloadBoard(projectID: Int, viewID: Int?) async throws -> KanbanDownload {
        calls += 1
        requestedViews.append(viewID)
        await beforeDownloadResponse?(viewID)
        if delay {
            try await Task.sleep(for: .milliseconds(100))
        }
        if let failure {
            throw failure
        }
        guard let viewID, viewID != result.viewID else { return result }
        if let error = boardFailures[viewID] {
            throw error
        }
        guard let board = extraBoards[viewID] else { throw VikunjaError.notFound }
        return board
    }

    func fetchBuckets(projectID: Int) async throws -> [KanbanBucket] {
        result.buckets
    }

    func moveTask(taskID: Int, toBucketID: Int, projectID: Int, viewID: Int?) async throws -> VikunjaTask {
        throw VikunjaError.notFound
    }

    func createTask(_ task: VikunjaTask, bucketID: Int, projectID: Int) async throws -> VikunjaTask {
        guard acceptsCreations else { throw VikunjaError.notFound }
        creationCalls += 1
        if let creationFailure {
            throw creationFailure
        }
        let created = VikunjaTask(id: .remote(499 + creationCalls), title: task.title, projectID: task.projectID)
        var buckets = result.buckets
        if let index = buckets.firstIndex(where: { $0.id == bucketID }) {
            buckets[index].tasks.append(created)
        }
        result = KanbanDownload(
            viewID: result.viewID, mode: result.mode, filterQuery: result.filterQuery,
            defaultBucketID: result.defaultBucketID, doneBucketID: result.doneBucketID, buckets: buckets,
        )
        return created
    }
}

struct KanbanCapabilities: CapabilityProvider {
    var enabled = true
    func serverInfo() async throws -> VikunjaServerInfo {
        throw VikunjaError.notFound
    }

    func supports(_ feature: VikunjaFeature) async -> Bool {
        enabled
    }
}

struct KanbanSyncTests {
    private func board(
        _ tasks: [VikunjaTask], bucketID: Int = 20, viewID: Int = 10, positions: [Int: Double] = [:],
    ) -> KanbanDownload {
        KanbanDownload(
            viewID: viewID,
            mode: "manual",
            filterQuery: "",
            defaultBucketID: bucketID,
            doneBucketID: nil,
            buckets: [KanbanBucket(id: bucketID, title: "Todo", tasks: tasks)],
            taskPositions: positions,
        )
    }

    private func engine(
        _ store: LocalStore,
        accountID: UUID,
        remote: KanbanDownloadFake,
        enabled: Bool = true,
    ) -> SyncEngine {
        SyncEngine(
            localStore: store,
            projectRepository: FakeProjectRepository(),
            labelRepository: FakeLabelRepository(),
            taskRepository: FakeTaskRepository(),
            relationRepository: FakeTaskRelationRepository(),
            accountID: accountID,
            bucketRepository: remote,
            capabilityProvider: KanbanCapabilities(enabled: enabled),
        )
    }

    private func project(_ store: LocalStore, accountID: UUID) async throws -> UUID {
        let id = UUID()
        try await store.write { db in
            try ProjectRecord(
                localID: id,
                accountID: accountID,
                remoteID: 1,
                title: "Work",
                description: nil,
                isArchived: false,
                isFavorite: false,
                parentProjectLocalID: nil,
                position: 0,
                hexColor: "",
                serverUpdatedAt: nil,
            ).insert(db)
        }
        return id
    }

    @Test func `automatic snapshot keeps overlapping cards in server order after reopening`() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LocalStore(directory: directory)
        let accountID = UUID()
        _ = try await project(store, accountID: accountID)
        let shared = VikunjaTask(id: 100, title: "High priority", projectID: 1)
        let other = VikunjaTask(id: 101, title: "Second task", projectID: 1)
        let download = KanbanDownload(
            viewID: 10, mode: "filter", filterQuery: "", defaultBucketID: nil, doneBucketID: nil,
            buckets: [
                KanbanBucket(id: 0, title: "Open", tasks: [shared, other]),
                KanbanBucket(id: 1, title: "High Priority", tasks: [other, shared]),
                KanbanBucket(id: 2, title: "Done"),
            ],
            taskPositions: [100: 10, 101: 20],
        )
        let remote = KanbanDownloadFake(download)
        let sync = engine(store, accountID: accountID, remote: remote)
        try await sync.pullKanban(projectID: 1, viewID: 10)
        let reopened = try LocalStore(directory: directory)
        let repository = OfflineKanbanBoardRepository(
            localStore: reopened, accountID: accountID, syncRequester: NoopKanbanSyncRequester(),
        )
        let original = try await repository.fetchBoard(projectID: 1, viewID: 10)
        guard case let .available(snapshot) = original else {
            Issue.record("Expected an automatic board from the reopened database"); return
        }
        #expect(snapshot.buckets.map(\.id) == [0, 1, 2])
        #expect(snapshot.buckets.map { $0.tasks.map(\.id) } == [[100, 101], [101, 100], []])
        #expect(snapshot.buckets[0].tasks.first == snapshot.buckets[1].tasks.last)
        #expect(try await reopened.read { try TaskRecord.fetchCount($0) } == 2)
        #expect(!snapshot.supportsWrites)
        #expect(!snapshot.supportsTaskCreation)

        await remote.set(KanbanDownload(
            viewID: 10, mode: "filter", filterQuery: "", defaultBucketID: nil, doneBucketID: nil,
            buckets: [KanbanBucket(id: 0, title: "Invalid", tasks: [shared, shared])],
        ))
        await #expect(throws: VikunjaError.self) { try await sync.pullKanban(projectID: 1, viewID: 10) }
        #expect(try await repository.fetchBoard(projectID: 1, viewID: 10) == original)

        await remote.set(KanbanDownload(
            viewID: 10, mode: "filter", filterQuery: "", defaultBucketID: nil, doneBucketID: nil,
            buckets: [
                KanbanBucket(id: 0, title: "Open", tasks: [other]),
                KanbanBucket(id: 1, title: "High Priority", tasks: [shared]),
            ],
        ))
        try await sync.pullKanban(projectID: 1, viewID: 10)
        guard case let .available(refreshed) = try await repository.fetchBoard(projectID: 1, viewID: 10) else {
            Issue.record("Expected refreshed columns"); return
        }
        #expect(refreshed.buckets.map { $0.tasks.map(\.id) } == [[101], [100]])
    }

    @Test func `catalog is available offline and downloads only the requested board`() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LocalStore(directory: directory)
        let accountID = UUID()
        _ = try await project(store, accountID: accountID)
        let task = VikunjaTask(id: 100, title: "Shared task", projectID: 1)
        let remote = KanbanDownloadFake(board([task], positions: [100: 20]))
        let catalog = [KanbanViewSummary(id: 11, title: "Support"), KanbanViewSummary(id: 10, title: "Sprint")]
        await remote.setCatalog(catalog, extraBoards: [board([task], bucketID: 30, viewID: 11, positions: [100: 40])])
        let sync = engine(store, accountID: accountID, remote: remote)
        try await sync.refreshKanban(projectID: 1, viewID: nil)

        let offline = try LocalStore(directory: directory)
        let repository = OfflineKanbanBoardRepository(
            localStore: offline, accountID: accountID, syncRequester: NoopKanbanSyncRequester(),
        )
        #expect(try await repository.fetchBoardCatalog(projectID: 1) == catalog)
        #expect(try await repository.fetchBoard(projectID: 1, viewID: 10) == .unavailable)
        #expect(await remote.requestedViews == [11])

        try await sync.refreshKanban(projectID: 1, viewID: 10)
        guard case let .available(support) = try await repository.fetchBoard(projectID: 1, viewID: 11),
              case let .available(sprint) = try await repository.fetchBoard(projectID: 1, viewID: 10)
        else { Issue.record("Expected both cached boards"); return }
        #expect(support.buckets.map(\.id) == [30])
        #expect(sprint.buckets.map(\.id) == [20])
        #expect(support.buckets[0].tasks.map(\.id) == sprint.buckets[0].tasks.map(\.id))
        #expect(try await store.read { try TaskRecord.fetchCount($0) } == 1)
        #expect(await remote.requestedViews == [11, 10])
    }

    @Test func `deleted board falls back and its pending creation can be redirected`() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LocalStore(directory: directory)
        let accountID = UUID()
        _ = try await project(store, accountID: accountID)
        let remote = KanbanDownloadFake(board([]))
        let sprint = KanbanViewSummary(id: 10, title: "Sprint")
        let support = KanbanViewSummary(id: 11, title: "Support")
        let supportBoard = board([], bucketID: 30, viewID: 11)
        await remote.setCatalog([sprint, support], extraBoards: [supportBoard])
        let sync = engine(store, accountID: accountID, remote: remote)
        try await sync.refreshKanban(projectID: 1, viewID: 10)
        let repository = OfflineKanbanBoardRepository(
            localStore: store, accountID: accountID, syncRequester: NoopKanbanSyncRequester(),
        )
        let task = try await repository.createTask(title: "Keep this draft", projectID: 1, viewID: 10, bucketID: 20)

        await remote.setCatalog([support], extraBoards: [supportBoard])
        try await sync.refreshKanban(projectID: 1, viewID: 10)
        #expect(try await repository.fetchBoardCatalog(projectID: 1) == [support])
        #expect(try await repository.fetchBoard(projectID: 1, viewID: 10) == .unavailable)
        #expect(await remote.requestedViews == [10, 11])
        try await sync.drainTaskMutations()

        let item = try #require(try await store.read { try MutationQueueRecord.fetchAll($0).first })
        #expect(item.needsConflictResolution)
        let operationID = try #require(item.id)
        let recovery = OfflineKanbanCreationRecovery(
            localStore: store, accountID: accountID, syncRequester: NoopKanbanSyncRequester(),
        )
        #expect(try await recovery.recoveryBuckets(operationID: operationID).map(\.id) == [30])
        try await recovery.retryCreation(operationID: operationID, bucketID: 30)
        guard case let .available(fallback) = try await repository.fetchBoard(projectID: 1, viewID: nil)
        else { Issue.record("Expected fallback board"); return }
        #expect(fallback.buckets[0].tasks.map(\.id) == [task.id])
        #expect(fallback.buckets[0].tasks.map(\.title) == ["Keep this draft"])
    }

    @Test func `download refresh failure and empty snapshot`() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LocalStore(directory: directory)
        let accountID = UUID()
        _ = try await project(store, accountID: accountID)
        let remote = KanbanDownloadFake(board([VikunjaTask(id: 100, title: "Server", projectID: 1)]))
        let sync = engine(store, accountID: accountID, remote: remote)
        let repository = OfflineKanbanBoardRepository(
            localStore: store, accountID: accountID, syncRequester: NoopKanbanSyncRequester(),
        )
        try await sync.pullKanban(projectID: .remote(1))
        let original = try await repository.fetchBoard(projectID: .remote(1), viewID: 10)
        await remote.fail()
        await #expect(throws: VikunjaError.offline) { try await sync.pullKanban(projectID: .remote(1)) }
        #expect(try await repository.fetchBoard(projectID: .remote(1), viewID: 10) == original)
        await remote.set(board([]))
        try await sync.pullKanban(projectID: .remote(1))
        guard case let .available(empty) = try await repository.fetchBoard(projectID: .remote(1), viewID: 10) else {
            Issue.record("Expected downloaded snapshot"); return
        }
        #expect(empty.buckets[0].tasks.isEmpty)
        #expect(try await store.read { try TaskRecord.fetchCount($0) } == 1)
    }

    @Test func `legacy cache stays readable and adopts server positions on complete refresh`() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LocalStore(directory: directory)
        let accountID = UUID()
        _ = try await project(store, accountID: accountID)
        let tasks = [
            VikunjaTask(id: 100, title: "First in old cache", projectID: 1),
            VikunjaTask(id: 101, title: "Second in old cache", projectID: 1),
        ]
        let remote = KanbanDownloadFake(board(tasks))
        let sync = engine(store, accountID: accountID, remote: remote)
        try await sync.pullKanban(projectID: .remote(1))
        // Reopen the existing store: no schema change or cache invalidation is required.
        let reopened = try LocalStore(directory: directory)
        let repository = OfflineKanbanBoardRepository(
            localStore: reopened, accountID: accountID, syncRequester: NoopKanbanSyncRequester(),
        )
        guard case let .available(legacy) = try await repository.fetchBoard(projectID: 1, viewID: 10) else {
            Issue.record("Missing legacy board"); return
        }
        #expect(legacy.buckets[0].tasks.map(\.id) == [.remote(100), .remote(101)])
        await remote.set(board(tasks, positions: [100: 900.5, 101: 300.25]))
        try await sync.pullKanban(projectID: 1)
        guard case let .available(refreshed) = try await repository.fetchBoard(projectID: 1, viewID: 10) else {
            Issue.record("Missing refreshed board"); return
        }
        #expect(refreshed.buckets[0].tasks.map(\.id) == [.remote(101), .remote(100)])
        #expect(try await store.read { try KanbanAssignmentRecord.fetchAll($0).map(\.position).sorted() }
            == [300.25, 900.5])
        // An unpositioned response must not replace known view positions with indices.
        await remote.set(board(tasks))
        try await sync.pullKanban(projectID: 1)
        guard case let .available(unpositioned) = try await repository.fetchBoard(projectID: 1, viewID: 10) else {
            Issue.record("Missing cached board"); return
        }
        #expect(unpositioned.buckets[0].tasks.map(\.id) == [.remote(101), .remote(100)])
    }

    @Test func `pending edits placements and deletes are preserved`() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LocalStore(directory: directory)
        let accountID = UUID()
        _ = try await project(store, accountID: accountID)
        let remote = KanbanDownloadFake(board([VikunjaTask(id: 100, title: "Server", projectID: 1)]))
        let sync = engine(store, accountID: accountID, remote: remote)
        try await sync.pullKanban(projectID: .remote(1))
        let localID = try await store.write { db in
            var task = try #require(TaskRecord.fetchAll(db).first)
            task.title = "Local edit"
            try task.update(db)
            var mutation = MutationQueueRecord(
                id: nil,
                accountID: accountID,
                entityType: .task,
                operation: .update,
                targetLocalID: task.localID,
                payload: nil,
                createdAt: Date(),
                retryCount: 0,
                lastError: nil,
                status: .pending,
                needsConflictResolution: false,
            )
            try mutation.insert(db)
            return task.localID
        }
        await remote.set(board([VikunjaTask(id: 100, title: "Remote edit", projectID: 1)], bucketID: 21))
        await #expect(throws: VikunjaError.notFound) { try await sync.pullKanban(projectID: .remote(1)) }
        #expect(try await store.read { try TaskRecord.fetchOne($0, key: localID)?.title } == "Local edit")
        #expect(try await store.read { try KanbanBucketRecord.fetchAll($0).map(\.remoteID).sorted() } == [20])
        try await store.write { db in
            var mutation = try #require(MutationQueueRecord.fetchAll(db).first)
            mutation.operation = .delete
            try mutation.update(db)
        }
        try await sync.pullKanban(projectID: .remote(1))
        #expect(try await store.read { try KanbanAssignmentRecord.fetchCount($0) } == 0)
        #expect(try await store.read { try TaskRecord.fetchCount($0) } == 1)
    }

    @Test func `local creation and other account survive refresh`() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LocalStore(directory: directory)
        let accountID = UUID()
        _ = try await project(store, accountID: accountID)
        let remote = KanbanDownloadFake(board([]))
        let sync = engine(store, accountID: accountID, remote: remote)
        try await sync.pullKanban(projectID: .remote(1))
        let otherID = UUID()
        _ = try await project(store, accountID: otherID)
        try await engine(store, accountID: otherID, remote: remote).pullKanban(projectID: .remote(1))
        let localID = UUID()
        try await store.write { db in
            let view = try #require(KanbanViewRecord.fetchAll(db).first { $0.accountID == accountID })
            let bucket = try #require(KanbanBucketRecord.fetchAll(db).first { $0.accountID == accountID })
            try TaskRecord(
                localID: localID,
                accountID: accountID,
                remoteID: nil,
                title: "Offline create",
                description: nil,
                isDone: false,
                dueDate: nil,
                priority: 0,
                projectLocalID: view.projectLocalID,
                serverUpdatedAt: nil,
            ).insert(db)
            try KanbanAssignmentRecord(
                accountID: accountID,
                projectLocalID: view.projectLocalID,
                viewLocalID: view.localID,
                bucketLocalID: bucket.localID,
                taskLocalID: localID,
                position: 0,
            ).insert(db)
            var mutation = MutationQueueRecord(
                id: nil,
                accountID: accountID,
                entityType: .task,
                operation: .create,
                targetLocalID: localID,
                payload: nil,
                createdAt: Date(),
                retryCount: 0,
                lastError: nil,
                status: .pending,
                needsConflictResolution: false,
            )
            try mutation.insert(db)
        }
        try await sync.pullKanban(projectID: .remote(1))
        let repository = OfflineKanbanBoardRepository(
            localStore: store, accountID: accountID, syncRequester: NoopKanbanSyncRequester(),
        )
        guard case let .available(snapshot) = try await repository.fetchBoard(projectID: .remote(1), viewID: 10) else {
            Issue.record("Missing board"); return
        }
        #expect(snapshot.buckets[0].tasks.map(\.id) == [.local(localID)])
        #expect(try await store.read { try KanbanViewRecord.fetchCount($0) } == 2)
    }

    @Test func `unsupported server makes no board requests and invalid snapshot rolls back`() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LocalStore(directory: directory)
        let accountID = UUID()
        _ = try await project(store, accountID: accountID)
        let remote = KanbanDownloadFake(board([VikunjaTask(id: 100, title: "Wrong project", projectID: 2)]))
        try await engine(store, accountID: accountID, remote: remote, enabled: false).pullKanban(projectID: .remote(1))
        #expect(await remote.calls == 0)
        await #expect(throws: VikunjaError.self) {
            try await engine(store, accountID: accountID, remote: remote).pullKanban(projectID: .remote(1))
        }
        #expect(try await store.read { try KanbanViewRecord.fetchCount($0) } == 0)
        #expect(try await store.read { try TaskRecord.fetchCount($0) } == 0)
        await #expect(throws: VikunjaError.notFound) {
            try await engine(store, accountID: UUID(), remote: remote).pullKanban(projectID: .remote(1))
        }
        #expect(await remote.calls == 1)
    }
}

import Foundation
import GRDB
import Testing
import VikunjaCore
@testable import VikunjaPersistence

private actor MovingKanbanRemote: BucketRepositoryProtocol {
    var tasks = [100: VikunjaTask(
        id: 100,
        title: "Task",
        projectID: 1,
        updated: Date(timeIntervalSince1970: 1_700_000_000),
    )]
    var placements = [100: 20]
    var positions: [Int: Double] = [100: 200]
    var availableBuckets = [20, 21, 22]
    var moveHook: (@Sendable () async throws -> Void)?
    var createHook: (@Sendable () async throws -> Void)?
    var readHook: (@Sendable () async throws -> Void)?
    var failure: VikunjaError?
    var recurring = false
    var hasSecondBoard = false
    private(set) var moved: [Int] = []
    private(set) var created: [Int] = []

    func fetchTask(_ id: EntityID) throws -> VikunjaTask {
        try #require(id.remoteValue.flatMap { tasks[$0] })
    }

    func saveTask(_ task: VikunjaTask) {
        if let id = task.id.remoteValue {
            tasks[id] = task
        }
    }

    func populateDestinationColumns() {
        for (id, bucket, position) in [(101, 21, 100.0), (102, 21, 300.0), (103, 22, 100.0), (104, 22, 300.0)] {
            tasks[id] = VikunjaTask(id: .remote(id), title: "Neighbor", isDone: bucket == 22, projectID: 1)
            placements[id] = bucket
            positions[id] = position
        }
    }

    func setMoveHook(_ hook: (@Sendable () async throws -> Void)?) {
        moveHook = hook
    }

    func setCreateHook(_ hook: (@Sendable () async throws -> Void)?) {
        createHook = hook
    }

    func setReadHook(_ hook: (@Sendable () async throws -> Void)?) {
        readHook = hook
    }

    func setFailure(_ error: VikunjaError?) {
        failure = error
    }

    func removeDestination() {
        availableBuckets = [20, 21]
    }

    func setRecurring() {
        recurring = true
    }

    func enableSecondBoard() {
        hasSecondBoard = true
    }

    func setPlacement(_ bucketID: Int) {
        placements[100] = bucketID
        tasks[100]?.isDone = bucketID == 22
    }

    func setTaskPosition(taskID: Int, viewID: Int, position: Double) async throws -> TaskViewPosition {
        throw VikunjaError.notFound
    }

    func downloadBoard(projectID: Int, viewID: Int?) async throws -> KanbanDownload {
        if viewID == 11, hasSecondBoard {
            return KanbanDownload(
                viewID: 11, mode: "manual", filterQuery: "", defaultBucketID: 30, doneBucketID: 32,
                buckets: [
                    KanbanBucket(id: 30, title: "Inbox", tasks: tasks.values.filter { !$0.isDone }),
                    KanbanBucket(id: 32, title: "Closed", isDoneBucket: true, tasks: tasks.values.filter(\.isDone)),
                ],
            )
        }
        let buckets = availableBuckets.map { id in
            KanbanBucket(
                id: id,
                title: "Column",
                isDoneBucket: id == 22,
                tasks: tasks.filter { placements[$0.key] == id }.map(\.value),
            )
        }
        let result = KanbanDownload(
            viewID: 10,
            mode: "manual",
            filterQuery: "",
            defaultBucketID: 20,
            doneBucketID: 22,
            buckets: buckets,
            taskPositions: positions,
        )
        try await readHook?()
        return result
    }

    func fetchKanbanViews(projectID: Int) async throws -> [KanbanViewSummary] {
        [KanbanViewSummary(id: 10, title: "Board")]
    }

    func fetchBuckets(projectID: Int) async throws -> [KanbanBucket] {
        try await downloadBoard(projectID: projectID, viewID: nil).buckets
    }

    func createTask(_ task: VikunjaTask, bucketID: Int, projectID: Int) async throws -> VikunjaTask {
        created.append(bucketID)
        let result = VikunjaTask(
            id: .remote(500), title: task.title, isDone: task.isDone || bucketID == 22, projectID: task.projectID,
        )
        placements[500] = bucketID
        tasks[500] = result
        positions[500] = 400 // The authoritative download may correct provisional creation order.
        try await createHook?()
        return result
    }

    func moveTask(taskID: Int, toBucketID: Int, projectID: Int, viewID: Int?) async throws -> VikunjaTask {
        if viewID == 11, hasSecondBoard {
            moved.append(toBucketID)
            var task = try #require(tasks[taskID])
            task.isDone = toBucketID == 32
            if task.isDone {
                placements[taskID] = 22
            }
            task.updated = Date()
            tasks[taskID] = task
            return task
        }
        #expect(viewID == 10)
        moved.append(toBucketID)
        if let failure {
            switch failure {
            case .server, .bucketFull: throw failure
            default: break // Unknown outcomes can happen after the remote placement changed.
            }
        }
        var task = try #require(tasks[taskID])
        task.isDone = toBucketID == 22
        task.updated = Date()
        placements[taskID] = recurring && toBucketID == 22 ? 20 : toBucketID
        if recurring {
            task.isDone = false
        }
        tasks[taskID] = task
        try await moveHook?()
        if let failure {
            throw failure
        }
        return task
    }
}

struct KanbanMovementTests {
    private struct Fixture: Sendable {
        let store: LocalStore
        let directory: URL
        let accountID: UUID
        let board: OfflineKanbanBoardRepository
        let tasks: OfflineTaskRepository
        let taskRemote: FakeTaskRepository
        let remote: MovingKanbanRemote
        let engine: SyncEngine
    }

    private func fixture() async throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LocalStore(directory: directory)
        let accountID = UUID()
        try await store.write { db in
            try ProjectRecord(
                localID: UUID(),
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
        let remote = MovingKanbanRemote()
        let taskRemote = FakeTaskRepository()
        taskRemote.fetchTaskResponse = { try await remote.fetchTask($0) }
        taskRemote.beforeUpdateResponse = {
            if let task = taskRemote.updatedTasks.last {
                var response = taskRemote.updateResponse ?? task
                response.updated = Date()
                await remote.saveTask(response)
            }
        }
        let engine = SyncEngine(
            localStore: store,
            projectRepository: FakeProjectRepository(),
            labelRepository: FakeLabelRepository(),
            taskRepository: taskRemote,
            relationRepository: FakeTaskRelationRepository(),
            taskBulkUpdateRepository: taskRemote,
            accountID: accountID,
            bucketRepository: remote,
            capabilityProvider: KanbanCapabilities(),
        )
        try await engine.pullKanban(projectID: .remote(1))
        return Fixture(
            store: store,
            directory: directory,
            accountID: accountID,
            board: OfflineKanbanBoardRepository(
                localStore: store,
                accountID: accountID,
                syncRequester: NoopKanbanSyncRequester(),
            ),
            tasks: OfflineTaskRepository(
                localStore: store,
                accountID: accountID,
                syncRequester: NoopKanbanSyncRequester(),
            ),
            taskRemote: taskRemote,
            remote: remote,
            engine: engine,
        )
    }

    @discardableResult
    private func move(_ fixture: Fixture, to bucketID: Int, taskID: EntityID = .remote(100)) async throws -> VikunjaTask {
        try await fixture.board.moveTask(taskID: taskID, projectID: .remote(1), viewID: 10, bucketID: bucketID)
    }

    private func queue(_ fixture: Fixture) async throws -> [MutationQueueRecord] {
        try await fixture.store.read { try MutationQueueRecord.fetchAll($0) }
    }

    private func location(_ fixture: Fixture, taskID: EntityID = .remote(100)) async throws -> Int? {
        guard case let .available(board) = try await fixture.board.fetchBoard(projectID: .remote(1), viewID: 10) else {
            return nil
        }
        return board.buckets.first { $0.tasks.contains { $0.id == taskID } }?.id
    }

    private func order(_ fixture: Fixture, bucketID: Int) async throws -> [EntityID] {
        guard case let .available(board) = try await fixture.board.fetchBoard(projectID: .remote(1), viewID: 10) else {
            Issue.record("Missing board"); return []
        }
        return board.buckets.first { $0.id == bucketID }?.tasks.map(\.id) ?? []
    }

    @Test func `moving to done refreshes the other cached board with the same task`() async throws {
        let fixture = try await fixture()
        await fixture.remote.enableSecondBoard()
        try await fixture.engine.pullKanban(projectID: 1, viewID: 11)
        _ = try await move(fixture, to: 22)
        guard case let .available(optimistic) = try await fixture.board.fetchBoard(projectID: 1, viewID: 11)
        else { Issue.record("Missing second board"); return }
        #expect(optimistic.buckets.first { $0.id == 32 }?.tasks.map(\.isDone) == [true])
        try await fixture.engine.drainTaskMutations()

        guard case let .available(support) = try await fixture.board.fetchBoard(projectID: 1, viewID: 11)
        else { Issue.record("Missing second board"); return }
        #expect(support.buckets.first { $0.id == 30 }?.tasks.isEmpty == true)
        #expect(support.buckets.first { $0.id == 32 }?.tasks.map(\.isDone) == [true])
        #expect(try await fixture.store.read { try TaskRecord.fetchCount($0) } == 1)
    }

    @Test func `moving an unsubmitted task in another view preserves both intents`() async throws {
        let fixture = try await fixture()
        await fixture.remote.enableSecondBoard()
        try await fixture.engine.pullKanban(projectID: 1, viewID: 11)
        let local = try await fixture.board.createTask(title: "Draft", projectID: 1, viewID: 10, bucketID: 20)
        _ = try await fixture.board.setCompletion(taskID: local.id, projectID: 1, viewID: 10, isDone: true)
        _ = try await fixture.board.moveTask(taskID: local.id, projectID: 1, viewID: 11, bucketID: 30)

        let pending = try await queue(fixture)
        let creation = try #require(pending.first { $0.operation == .create })
        let move = try #require(pending.first { $0.operation == .moveBucket })
        let creationPayload = try KanbanLocalMutations.decode(TaskCreateOrUpdatePayload.self, item: creation)
        let movePayload = try KanbanLocalMutations.decode(KanbanMovePayload.self, item: move)
        #expect(creationPayload.kanbanDestination == KanbanCreationDestination(viewID: 10, bucketID: 22))
        #expect(movePayload.viewID == 11)
        #expect(movePayload.bucketID == 30)
        #expect(!movePayload.isDone)

        try await fixture.engine.drainTaskMutations()
        #expect(await fixture.remote.created == [22])
        #expect(await fixture.remote.moved == [30])
        #expect(try await queue(fixture).isEmpty)
        #expect(try await fixture.tasks.fetchTask(id: 500).isDone == false)
    }

    @Test func `moves around a completion on another board replay in order`() async throws {
        let fixture = try await fixture()
        await fixture.remote.enableSecondBoard()
        try await fixture.engine.pullKanban(projectID: 1, viewID: 11)
        _ = try await move(fixture, to: 21)
        _ = try await fixture.board.moveTask(taskID: 100, projectID: 1, viewID: 11, bucketID: 32)
        _ = try await move(fixture, to: 21)

        try await fixture.engine.drainTaskMutations()

        #expect(await fixture.remote.moved == [21, 32, 21])
        #expect(try await fixture.tasks.fetchTask(id: 100).isDone == false)
        #expect(try await queue(fixture).isEmpty)
    }

    @Test func `moving into a populated column keeps view order before and after acknowledgement`() async throws {
        let fixture = try await fixture()
        await fixture.remote.populateDestinationColumns()
        try await fixture.engine.pullKanban(projectID: .remote(1))
        try await move(fixture, to: 21)
        let expected: [EntityID] = [.remote(101), .remote(100), .remote(102)]
        #expect(try await order(fixture, bucketID: 21) == expected)
        try await fixture.engine.drainTaskMutations()
        #expect(try await queue(fixture).isEmpty)
        // Movement responses contain no authoritative position; they must not append the task.
        #expect(try await order(fixture, bucketID: 21) == expected)
        try await fixture.engine.pullKanban(projectID: .remote(1))
        #expect(try await order(fixture, bucketID: 21) == expected)
    }

    @Test func `offline creations appear newest first above downloaded tasks`() async throws {
        let fixture = try await fixture()
        let first = try await fixture.board.createTask(title: "First", projectID: 1, viewID: 10, bucketID: 20)
        let second = try await fixture.board.createTask(title: "Second", projectID: 1, viewID: 10, bucketID: 20)
        let expected: [EntityID] = [second.id, first.id, .remote(100)]
        #expect(try await order(fixture, bucketID: 20) == expected)
        try await fixture.engine.pullKanban(projectID: .remote(1))
        #expect(try await order(fixture, bucketID: 20) == expected)
    }

    @Test func `creation acknowledgement keeps provisional order until server download`() async throws {
        let fixture = try await fixture()
        let created = try await fixture.board.createTask(title: "New", projectID: 1, viewID: 10, bucketID: 20)
        #expect(try await order(fixture, bucketID: 20) == [created.id, .remote(100)])
        try await fixture.engine.drainTaskMutations()
        #expect(try await order(fixture, bucketID: 20) == [.remote(500), .remote(100)])
        try await fixture.engine.pullKanban(projectID: .remote(1))
        #expect(try await order(fixture, bucketID: 20) == [.remote(100), .remote(500)])
    }

    @Test func `completion preserves view position in a populated done column`() async throws {
        let fixture = try await fixture()
        await fixture.remote.populateDestinationColumns()
        try await fixture.engine.pullKanban(projectID: .remote(1))
        _ = try await fixture.tasks.setCompletion(taskIDs: [100], isDone: true)
        #expect(try await order(fixture, bucketID: 22) == [.remote(103), .remote(100), .remote(104)])
        _ = try await fixture.tasks.setCompletion(taskIDs: [100], isDone: false)
        #expect(try await order(fixture, bucketID: 20) == [.remote(100)])
    }

    @Test func `bulk completion updates cached board placement without a bucket mutation`() async throws {
        let fixture = try await fixture()
        _ = try await fixture.tasks.setCompletion(taskIDs: [100], isDone: true)
        #expect(try await location(fixture) == 22)
        #expect(try await queue(fixture).map(\.operation) == [.setCompletion])
        _ = try await fixture.tasks.setCompletion(taskIDs: [100], isDone: false)
        #expect(try await location(fixture) == 20)
        #expect(try await queue(fixture).map(\.operation) == [.setCompletion])
    }

    @Test func `bulk completion during a move wins over its older response`() async throws {
        let fixture = try await fixture()
        fixture.taskRemote.tasks = try await [fixture.tasks.fetchTask(id: 100)]
        _ = try await move(fixture, to: 21)
        let tasks = fixture.tasks
        await fixture.remote.setMoveHook {
            _ = try await tasks.setCompletion(taskIDs: [100], isDone: true)
        }
        try await fixture.engine.drainTaskMutations()
        #expect(try await fixture.tasks.fetchTask(id: 100).isDone)
        #expect(try await location(fixture) == 22)
        try await fixture.engine.drainTaskMutations()
        #expect(fixture.taskRemote.completionCalls.count == 1)
        #expect(try await queue(fixture).isEmpty)
    }

    @Test func `a later move out of done supersedes pending bulk completion`() async throws {
        let fixture = try await fixture()
        _ = try await fixture.tasks.setCompletion(taskIDs: [100], isDone: true)
        _ = try await move(fixture, to: 21)
        #expect(try await fixture.tasks.fetchTask(id: 100).isDone == false)
        #expect(try await queue(fixture).map(\.operation) == [.moveBucket])
        try await fixture.engine.drainTaskMutations()
        #expect(fixture.taskRemote.completionCalls.isEmpty)
    }

    @Test func `no op coalescing completion and restart`() async throws {
        let fixture = try await fixture()
        try await move(fixture, to: 20)
        #expect(try await queue(fixture).isEmpty)
        try await move(fixture, to: 21)
        let completed = try await move(fixture, to: 22)
        #expect(completed.isDone)
        #expect(try await fixture.tasks.fetchTask(id: .remote(100)).isDone)
        #expect(try await queue(fixture).count == 1)
        let reopened = try LocalStore(directory: fixture.directory)
        let repository = OfflineKanbanBoardRepository(
            localStore: reopened,
            accountID: fixture.accountID,
            syncRequester: NoopKanbanSyncRequester(),
        )
        guard case let .available(board) = try await repository.fetchBoard(projectID: .remote(1), viewID: 10) else {
            Issue.record("Missing cached board"); return
        }
        #expect(board.buckets[2].tasks.map(\.id) == [.remote(100)])
        try await fixture.engine.drainTaskMutations()
        #expect(await fixture.remote.moved == [22])
        #expect(try await queue(fixture).isEmpty)
        let reopenedTask = try await move(fixture, to: 21)
        #expect(!reopenedTask.isDone)
    }

    @Test func `local creation movement folds into one post`() async throws {
        let fixture = try await fixture()
        let task = try await fixture.board.createTask(title: "Local", projectID: .remote(1), viewID: 10, bucketID: 20)
        try await move(fixture, to: 22, taskID: task.id)
        #expect(try await queue(fixture).map(\.operation) == [.create])
        try await fixture.engine.drainTaskMutations()
        #expect(await fixture.remote.created == [22])
        #expect(await fixture.remote.moved.isEmpty)
        #expect(try await location(fixture, taskID: .remote(500)) == 22)
    }

    @Test func `movement during creation waits for remote identity`() async throws {
        let fixture = try await fixture()
        let task = try await fixture.board.createTask(title: "Local", projectID: .remote(1), viewID: 10, bucketID: 20)
        await fixture.remote.setCreateHook {
            try await fixture.board.moveTask(taskID: task.id, projectID: .remote(1), viewID: 10, bucketID: 22)
        }
        try await fixture.engine.drainTaskMutations()
        #expect(try await queue(fixture).map(\.operation) == [.moveBucket])
        try await fixture.engine.drainTaskMutations()
        #expect(await fixture.remote.created == [20])
        #expect(await fixture.remote.moved == [22])
        #expect(try await location(fixture, taskID: .remote(500)) == 22)
    }

    @Test func `old response does not overwrite newer move or completion`() async throws {
        let fixture = try await fixture()
        try await move(fixture, to: 21)
        await fixture.remote.setMoveHook {
            _ = try await fixture.board.moveTask(taskID: .remote(100), projectID: .remote(1), viewID: 10, bucketID: 22)
        }
        try await fixture.engine.drainTaskMutations()
        #expect(try await location(fixture) == 22)
        #expect(try await fixture.tasks.fetchTask(id: .remote(100)).isDone)
        #expect(try await queue(fixture).count == 1)
        await fixture.remote.setMoveHook(nil)
        try await fixture.engine.drainTaskMutations()
        #expect(await fixture.remote.moved == [21, 22])
        #expect(try await queue(fixture).isEmpty)
    }

    @Test func `detail completion supersedes queued and in flight movement`() async throws {
        let fixture = try await fixture()
        try await move(fixture, to: 21)
        await fixture.remote.setMoveHook {
            var task = try await fixture.tasks.fetchTask(id: .remote(100))
            task.isDone = true
            _ = try await fixture.tasks.update(task)
        }
        try await fixture.engine.drainTaskMutations()
        #expect(try await location(fixture) == 22)
        #expect(try await queue(fixture).map(\.operation) == [.update])
        await fixture.remote.setMoveHook(nil)
        try await fixture.engine.drainTaskMutations()
        #expect(fixture.taskRemote.updatedTasks.first?.isDone == true)
        var task = try await fixture.tasks.fetchTask(id: .remote(100))
        task.isDone = false
        _ = try await fixture.tasks.update(task)
        #expect(try await location(fixture) == 20)
    }

    @Test func `atomic failure rolls back position and completion`() async throws {
        let fixture = try await fixture()
        try await fixture.store.write { db in
            try db.execute(sql: """
            CREATE TRIGGER reject_move BEFORE INSERT ON mutationQueueItem
            WHEN NEW.operation = 'moveBucket'
            BEGIN SELECT RAISE(ABORT, 'Simulated failure'); END;
            """)
        }
        await #expect(throws: DatabaseError.self) { try await move(fixture, to: 22) }
        #expect(try await location(fixture) == 20)
        #expect(try await fixture.tasks.fetchTask(id: .remote(100)).isDone == false)
        #expect(try await queue(fixture).isEmpty)
    }

    @Test func `downloaded snapshot and delayed snapshot preserve local intent`() async throws {
        let fixture = try await fixture()
        try await move(fixture, to: 21)
        try await fixture.engine.pullKanban(projectID: .remote(1))
        #expect(try await location(fixture) == 21)
        await fixture.remote.setReadHook {
            _ = try await fixture.board.moveTask(taskID: .remote(100), projectID: .remote(1), viewID: 10, bucketID: 22)
        }
        await #expect(throws: VikunjaError.self) { try await fixture.engine.pullKanban(projectID: .remote(1)) }
        #expect(try await location(fixture) == 22)
    }

    @Test func `concurrent remote movement wins and a later local choice is allowed`() async throws {
        let fixture = try await fixture()
        try await move(fixture, to: 22)
        await fixture.remote.setPlacement(21)
        try await fixture.engine.drainTaskMutations()
        #expect(await fixture.remote.moved.isEmpty)
        #expect(try await queue(fixture).isEmpty)
        #expect(try await location(fixture) == 21)
        try await move(fixture, to: 20)
        try await move(fixture, to: 22)
        try await fixture.engine.drainTaskMutations()
        #expect(await fixture.remote.moved == [22])
        #expect(try await queue(fixture).isEmpty)
    }

    @Test(arguments: [VikunjaError.bucketFull, .server(message: "Full", statusCode: 412)])
    func `definitively rejected move returns to the server placement`(error: VikunjaError) async throws {
        let fixture = try await fixture()
        try await move(fixture, to: 22)
        await fixture.remote.setFailure(error)
        try await fixture.engine.drainTaskMutations()
        #expect(await fixture.remote.moved == [22])
        #expect(try await queue(fixture).isEmpty)
        #expect(try await location(fixture) == 20)
    }

    @Test func `unconfirmed move remains visible without automatic replay`() async throws {
        let fixture = try await fixture()
        try await move(fixture, to: 22)
        await fixture.remote.setFailure(.timeout)
        try await fixture.engine.drainTaskMutations()
        try await fixture.engine.drainTaskMutations()
        #expect(await fixture.remote.moved == [22])
        let pending = try await fixture.store.pendingSyncOperations(accountID: fixture.accountID)
        #expect(pending.first?.failureMessage != nil)
        #expect(pending.first?.action == .moveBucket)
        #expect(try await location(fixture) == 22)
    }

    @Test func `a new placement can resolve an unconfirmed completion move`() async throws {
        let fixture = try await fixture()
        await fixture.remote.setFailure(.server(message: "Unavailable", statusCode: 503))
        try await move(fixture, to: 22)
        try await fixture.engine.drainTaskMutations()

        await fixture.remote.setFailure(nil)
        try await move(fixture, to: 21)
        try await fixture.engine.drainTaskMutations()

        #expect(await fixture.remote.moved == [22, 21])
        #expect(try await location(fixture) == 21)
        #expect(try await queue(fixture).isEmpty)
    }

    @Test func `deletion during movement does not leave orphaned work`() async throws {
        let fixture = try await fixture()
        try await move(fixture, to: 21)
        await fixture.remote.setMoveHook { try await fixture.tasks.delete(id: .remote(100)) }
        try await fixture.engine.drainTaskMutations()
        #expect(try await queue(fixture).map(\.operation) == [.delete])
        try await fixture.engine.drainTaskMutations()
        #expect(try await queue(fixture).isEmpty)
        #expect(try await fixture.tasks.fetchTasks(projectID: .remote(1)).isEmpty)
    }

    @Test func `deleted destination and deletion before upload do not send moves`() async throws {
        let fixture = try await fixture()
        try await move(fixture, to: 22)
        await fixture.remote.removeDestination()
        try await fixture.engine.drainTaskMutations()
        #expect(await fixture.remote.moved.isEmpty)
        #expect(try await queue(fixture).first?.needsConflictResolution == true)
        try await fixture.tasks.delete(id: .remote(100))
        #expect(try await queue(fixture).map(\.operation) == [.moveBucket, .delete])
        try await fixture.engine.drainTaskMutations()
        #expect(await fixture.remote.moved.isEmpty)
        #expect(try await queue(fixture).isEmpty)
    }

    @Test func `recurring response uses server completion and default placement`() async throws {
        let fixture = try await fixture()
        await fixture.remote.setRecurring()
        try await move(fixture, to: 22)
        try await fixture.engine.drainTaskMutations()
        #expect(try await location(fixture) == 20)
        #expect(try await fixture.tasks.fetchTask(id: .remote(100)).isDone == false)
    }

    @Test func `edit during movement rebases against our own server write`() async throws {
        let fixture = try await fixture()
        try await move(fixture, to: 21)
        await fixture.remote.setMoveHook {
            var task = try await fixture.tasks.fetchTask(id: .remote(100))
            task.title = "Edited during movement"
            _ = try await fixture.tasks.update(task)
        }
        try await fixture.engine.drainTaskMutations()
        try await fixture.engine.drainTaskMutations()
        #expect(fixture.taskRemote.updatedTasks.map(\.title) == ["Edited during movement"])
        #expect(try await queue(fixture).isEmpty)
    }

    @Test func `detail completion uses recurring server response`() async throws {
        let fixture = try await fixture()
        var task = try await fixture.tasks.fetchTask(id: .remote(100))
        task.isDone = true
        _ = try await fixture.tasks.update(task)
        var nextOccurrence = task
        nextOccurrence.isDone = false
        nextOccurrence.dueDate = Date(timeIntervalSince1970: 1_900_000_000)
        fixture.taskRemote.updateResponse = nextOccurrence
        try await fixture.engine.drainTaskMutations()
        #expect(try await fixture.tasks.fetchTask(id: .remote(100)).isDone == false)
        #expect(try await location(fixture) == 20)
        #expect(try await queue(fixture).isEmpty)
    }

    @Test func `changing project cancels unsent movements`() async throws {
        let fixture = try await fixture()
        try await move(fixture, to: 21)
        try await fixture.store.write { db in
            try ProjectRecord(
                localID: UUID(),
                accountID: fixture.accountID,
                remoteID: 2,
                title: "Other",
                description: nil,
                isArchived: false,
                isFavorite: false,
                parentProjectLocalID: nil,
                position: 0,
                hexColor: "",
                serverUpdatedAt: nil,
            ).insert(db)
        }
        var task = try await fixture.tasks.fetchTask(id: .remote(100))
        task.projectID = .remote(2)
        _ = try await fixture.tasks.update(task)
        #expect(try await queue(fixture).map(\.operation) == [.update])
        try await fixture.engine.drainTaskMutations()
        #expect(await fixture.remote.moved.isEmpty)
    }

    @Test func `quick add list detail and kanban share one local task`() async throws {
        let fixture = try await fixture()
        var task = try await fixture.tasks.create(VikunjaTask(id: .local(UUID()), title: "Quick add", projectID: 1))
        #expect(try await location(fixture, taskID: task.id) == 20)
        task.title = "Edited in detail"
        task.isDone = true
        _ = try await fixture.tasks.update(task)
        guard case let .available(board) = try await fixture.board.fetchBoard(projectID: .remote(1), viewID: nil) else {
            Issue.record("Missing selected board"); return
        }
        #expect(board.buckets[2].tasks.first?.title == "Edited in detail")
        try await move(fixture, to: 20, taskID: task.id)
        #expect(try await fixture.tasks.fetchTask(id: task.id).isDone == false)
        #expect(try await fixture.tasks.fetchTasks(projectID: .remote(1)).contains { $0.id == task.id })
        try await fixture.tasks.delete(id: task.id)
        #expect(try await location(fixture, taskID: task.id) == nil)
    }

    @Test func `invalid boundaries and interrupted movement are safe`() async throws {
        let fixture = try await fixture()
        await #expect(throws: VikunjaError.notFound) {
            try await fixture.board.moveTask(taskID: .remote(100), projectID: .remote(2), viewID: 10, bucketID: 22)
        }
        await #expect(throws: VikunjaError.notFound) {
            try await fixture.board.moveTask(taskID: .remote(100), projectID: .remote(1), viewID: 99, bucketID: 22)
        }
        try await move(fixture, to: 21)
        try await fixture.store.write { db in
            var item = try #require(MutationQueueRecord.fetchAll(db).first)
            item.status = .inFlight
            try item.update(db)
        }
        try await fixture.engine.drainTaskMutations()
        #expect(await fixture.remote.moved.isEmpty)
        #expect(try await queue(fixture).first?.status == .failed)
    }
}

extension KanbanMovementTests {
    private func setLimit(_ fixture: Fixture, bucketID: Int, limit: Int) async throws {
        try await fixture.store.write { db in
            var bucket = try #require(try KanbanBucketRecord.filter(Column("remoteID") == bucketID).fetchOne(db))
            bucket.limit = limit
            try bucket.update(db)
        }
    }

    @Test(arguments: [true, false])
    func `detail and board reopening reject a full default without changing queued intent`(fromBoard: Bool) async throws {
        let fixture = try await fixture()
        _ = try await fixture.tasks.setCompletion(taskIDs: [100], isDone: true)
        _ = try await fixture.board.createTask(title: "Occupant", projectID: 1, viewID: 10, bucketID: 20)
        try await setLimit(fixture, bucketID: 20, limit: 1)
        let before = try await queue(fixture)
        await #expect(throws: VikunjaError.bucketCapacity(column: "Column", project: "Work")) {
            if fromBoard {
                _ = try await fixture.board.setCompletion(taskID: 100, projectID: 1, viewID: 10, isDone: false)
            } else {
                var task = try await fixture.tasks.fetchTask(id: 100)
                task.isDone = false
                _ = try await fixture.tasks.update(task)
            }
        }
        #expect(try await fixture.tasks.fetchTask(id: 100).isDone)
        #expect(try await location(fixture) == 22)
        #expect(try await queue(fixture).map(\.payload) == before.map(\.payload))
        #expect(try await queue(fixture).map(\.id) == before.map(\.id))
    }

    @Test func `completion uses an explicit default different from the first bucket`() async throws {
        let fixture = try await fixture()
        try await fixture.store.write { db in
            var view = try #require(try KanbanViewRecord.fetchOne(db))
            view.defaultBucketID = 21
            try view.update(db)
        }
        _ = try await fixture.board.setCompletion(taskID: 100, projectID: 1, viewID: 10, isDone: true)
        _ = try await fixture.board.setCompletion(taskID: 100, projectID: 1, viewID: 10, isDone: false)
        #expect(try await location(fixture) == 21)
    }

    @Test func `reopening outside done preserves the full current bucket`() async throws {
        let fixture = try await fixture()
        try await move(fixture, to: 21)
        try await fixture.store.write { db in
            var row = try #require(try TaskRecord.filter(Column("remoteID") == 100).fetchOne(db))
            row.isDone = true // A completed task may have been placed outside Done by another client.
            try row.update(db)
        }
        try await setLimit(fixture, bucketID: 21, limit: 1)
        _ = try await fixture.board.setCompletion(taskID: 100, projectID: 1, viewID: 10, isDone: false)
        #expect(try await location(fixture) == 21)
        #expect(try await fixture.tasks.fetchTask(id: 100).isDone == false)
    }

    @Test(arguments: [true, false])
    func `completion rejects full done buckets through detail and bulk`(bulk: Bool) async throws {
        let fixture = try await fixture()
        _ = try await fixture.board.createTask(title: "Occupant", projectID: 1, viewID: 10, bucketID: 22)
        try await setLimit(fixture, bucketID: 22, limit: 1)
        let before = try await queue(fixture).map(\.payload)
        await #expect(throws: VikunjaError.bucketCapacity(column: "Column", project: "Work")) {
            if bulk {
                _ = try await fixture.tasks.setCompletion(taskIDs: [100], isDone: true)
            } else {
                var task = try await fixture.tasks.fetchTask(id: 100)
                task.isDone = true
                _ = try await fixture.tasks.update(task)
            }
        }
        #expect(try await location(fixture) == 20)
        #expect(try await fixture.tasks.fetchTask(id: 100).isDone == false)
        #expect(try await queue(fixture).map(\.payload) == before)
    }

    @Test func `ten task batch rolls back when only nine fit and succeeds after freeing capacity`() async throws {
        let fixture = try await fixture()
        var ids: [EntityID] = []
        for index in 0 ..< 10 {
            let task = try await fixture.board.createTask(title: "Task \(index)", projectID: 1, viewID: 10, bucketID: 22)
            ids.append(task.id)
        }
        try await setLimit(fixture, bucketID: 20, limit: 10) // One existing task, nine free slots.
        let selected = ids
        let before = try await queue(fixture).map(\.payload)
        await #expect(throws: VikunjaError.bucketCapacity(column: "Column", project: "Work")) {
            _ = try await fixture.tasks.setCompletion(taskIDs: selected, isDone: false)
        }
        #expect(try await queue(fixture).map(\.payload) == before)
        for id in selected {
            #expect(try await fixture.tasks.fetchTask(id: id).isDone)
            #expect(try await location(fixture, taskID: id) == 22)
        }
        // Pending deletion releases its slot, without a network connection.
        try await fixture.tasks.delete(id: 100)
        let result = try await fixture.tasks.setCompletion(taskIDs: selected, isDone: false)
        #expect(result.count == 10)
        #expect(result.allSatisfy { !$0.isDone })
        let reopened = try OfflineTaskRepository(
            localStore: LocalStore(directory: fixture.directory), accountID: fixture.accountID,
            syncRequester: NoopKanbanSyncRequester(),
        )
        #expect(try await reopened.fetchTask(id: selected[0]).isDone == false)
    }

    @Test func `capacity failure in another view rolls back every placement`() async throws {
        let fixture = try await fixture()
        try await fixture.store.write { db in
            let original = try #require(try KanbanViewRecord.fetchOne(db))
            var view = original
            view.localID = UUID()
            view.remoteID = 11
            view.doneBucketID = 30
            try view.insert(db)
            let originalBucket = try #require(try KanbanBucketRecord.filter(Column("remoteID") == 22).fetchOne(db))
            var bucket = originalBucket
            bucket.localID = UUID()
            bucket.viewLocalID = view.localID
            bucket.remoteID = 30
            bucket.limit = 1
            try bucket.insert(db)
            var occupant = try #require(try TaskRecord.fetchOne(db))
            occupant.localID = UUID()
            occupant.remoteID = 200
            try occupant.insert(db)
            try KanbanAssignmentRecord(
                accountID: fixture.accountID, projectLocalID: occupant.projectLocalID,
                viewLocalID: view.localID, bucketLocalID: bucket.localID,
                taskLocalID: occupant.localID, position: 1,
            ).insert(db)
        }
        await #expect(throws: VikunjaError.bucketCapacity(column: "Column", project: "Work")) {
            _ = try await fixture.board.setCompletion(taskID: 100, projectID: 1, viewID: 10, isDone: true)
        }
        #expect(try await location(fixture) == 20)
        #expect(try await fixture.tasks.fetchTask(id: 100).isDone == false)
        #expect(try await queue(fixture).isEmpty)
    }

    @Test func `an acknowledged server completion is applied even if the cached destination is full`() async throws {
        let fixture = try await fixture()
        var task = try await fixture.tasks.fetchTask(id: 100)
        task.isDone = true
        _ = try await fixture.tasks.update(task)
        let item = try #require(try await queue(fixture).first)
        _ = try await fixture.board.createTask(title: "Occupant", projectID: 1, viewID: 10, bucketID: 20)
        try await setLimit(fixture, bucketID: 20, limit: 1)
        task.isDone = false // The authoritative response can reopen a recurring task.
        try await fixture.engine.applyTaskPushResult(task, deleting: item)
        #expect(try await fixture.tasks.fetchTask(id: 100).isDone == false)
        #expect(try await location(fixture) == 20)
        #expect(try await queue(fixture).map(\.operation) == [.create])
    }

    @Test func `direct bucket movement cannot bypass cached capacity`() async throws {
        let fixture = try await fixture()
        _ = try await fixture.board.createTask(title: "Occupant", projectID: 1, viewID: 10, bucketID: 21)
        try await setLimit(fixture, bucketID: 21, limit: 1)
        await #expect(throws: VikunjaError.bucketCapacity(column: "Column", project: "Work")) {
            try await move(fixture, to: 21)
        }
        #expect(try await location(fixture) == 20)
    }
}

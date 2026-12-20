import Foundation
import Testing
import VikunjaCore
@testable import VikunjaPersistence

/// A person's choice per conflicting field: the server value drops the local
/// one, the local value is sent by the next sync.
struct TaskConflictResolutionTests {
    /// Refreshes run the engine the way the coordinator would.
    private struct EngineTrigger: SyncTriggering {
        let engine: SyncEngine

        func hasInitialSnapshot() async throws -> Bool {
            true
        }

        func prepare() async throws {}
        func refresh(scope _: SyncScope) async throws {
            try await engine.synchronize()
        }
    }

    private struct Fixture {
        let directory: URL
        let store: LocalStore
        let accountID: UUID
        let engine: SyncEngine
        let tasks: OfflineTaskRepository
        let network: FakeTaskRepository
        let resolver: OfflineTaskConflictResolver

        init() throws {
            self.directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            self.store = try LocalStore(directory: directory)
            self.accountID = UUID()
            let projects = FakeProjectRepository()
            projects.projects = [Project(id: 1, title: "Inbox")]
            let network = FakeTaskRepository()
            self.network = network
            network.tasks = [VikunjaTask(
                id: 10, title: "Original", description: "Notes", projectID: 1,
                updated: Date(timeIntervalSince1970: 1000),
            )]
            self.engine = SyncEngine(
                localStore: store, projectRepository: projects, labelRepository: FakeLabelRepository(),
                taskRepository: network, relationRepository: FakeTaskRelationRepository(),
                taskBulkUpdateRepository: network, commentRepository: FakeTaskCommentRepository(),
                accountID: accountID,
            )
            self.tasks = OfflineTaskRepository(
                localStore: store, accountID: accountID, syncRequester: NoopKanbanSyncRequester(),
            )
            self.resolver = OfflineTaskConflictResolver(
                localStore: store, accountID: accountID, syncTrigger: EngineTrigger(engine: engine),
                syncRequester: NoopKanbanSyncRequester(),
            )
        }

        /// Title and priority both conflict.
        func conflict() async throws -> (id: Int64, conflict: TaskConflict) {
            try await engine.synchronize()
            var task = try await tasks.fetchTask(id: 10)
            task.title = "Mine"
            task.priority = .high
            _ = try await tasks.update(task)
            network.tasks[0].title = "Theirs"
            network.tasks[0].priority = .low
            try await engine.drainTaskMutations()
            let operations = try await store.pendingSyncOperations(accountID: accountID)
            let operation = try #require(operations.first { $0.needsConflictResolution })
            #expect(operation.canResolveTaskConflict)
            let id = operation.id
            return try (id, #require(await resolver.conflict(operationID: id)))
        }

        func pending() async throws -> [PendingSyncOperation] {
            try await store.pendingSyncOperations(accountID: accountID)
        }
    }

    @Test
    func `remote deletion retains local edits and comments together across reopening`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.engine.synchronize()
        var task = try await fixture.tasks.fetchTask(id: 10)
        task.description = "<p>New notes from the phone</p>"
        _ = try await fixture.tasks.update(task)
        let comments = OfflineTaskCommentRepository(
            localStore: fixture.store, accountID: fixture.accountID, syncRequester: NoopKanbanSyncRequester(),
            currentUser: User(id: 9, username: "me"),
        )
        _ = try await comments.addComment("Unsynced comment", toTask: 10)
        fixture.network.tasks = []
        try await fixture.engine.pullTasks()
        try await fixture.engine.drainTaskMutations()
        try await fixture.engine.drainCommentMutations()

        await #expect(throws: VikunjaError.notFound) { try await fixture.tasks.fetchTask(id: 10) }
        #expect(fixture.network.updatedTasks.isEmpty)
        let reopened = try LocalStore(directory: fixture.directory)
        let pending = try await reopened.pendingSyncOperations(accountID: fixture.accountID)
        let operation = try #require(pending.first)
        #expect(pending.count == 1)
        #expect(operation.targetTitle == "Original")
        #expect(operation.unavailableTaskChanges == [
            .description("<p>New notes from the phone</p>"), .comment("Unsynced comment"),
        ])
        #expect(!operation.canResolveTaskConflict)
        try await reopened.discardConflictedPendingSyncOperation(id: operation.id, accountID: UUID())
        #expect(try await reopened.pendingSyncOperations(accountID: fixture.accountID) == pending)
        try await reopened.discardConflictedPendingSyncOperation(id: operation.id, accountID: fixture.accountID)
        #expect(try await reopened.pendingSyncOperations(accountID: fixture.accountID).isEmpty)
    }

    @Test
    func `an existing conflict becomes recoverable when the server deletes the task`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, conflict) = try await fixture.conflict()
        fixture.network.tasks = []
        await #expect(throws: TaskConflictTargetUnavailable.self) {
            try await fixture.resolver.refreshConflict(operationID: id)
        }
        await #expect(throws: TaskConflictTargetUnavailable.self) {
            try await fixture.resolver.resolveConflict(operationID: id, seen: conflict, choices: [.title: .local])
        }
        let pending = try await fixture.pending()
        let recovery = try #require(pending.first)
        #expect(pending.count == 1)
        #expect(recovery.id == id)
        #expect(!recovery.canResolveTaskConflict)
        #expect(recovery.unavailableTaskChanges?.contains(.title("Mine")) == true)
        #expect(try await fixture.resolver.conflict(operationID: id) == nil)
    }

    @Test
    func `missing task in a list preserves the edit when its identity is still accessible or cannot be checked`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.engine.synchronize()
        var task = try await fixture.tasks.fetchTask(id: 10)
        task.title = "Mine"
        _ = try await fixture.tasks.update(task)
        fixture.network.tasksByProjectID[1] = []
        try await fixture.engine.pullTasks()
        #expect(try await fixture.pending().first?.unavailableTaskChanges == nil)

        fixture.network.fetchTaskError = VikunjaError.unauthorized
        try await fixture.engine.pullTasks()
        #expect(try await fixture.pending().count == 1)
        #expect(try await fixture.pending().first?.unavailableTaskChanges == nil)
        #expect(try await fixture.tasks.fetchTask(id: 10).title == "Mine")
    }

    @Test
    func `a local deletion drains when the task is already gone`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.engine.synchronize()
        try await fixture.tasks.delete(id: 10)
        fixture.network.tasks = []
        try await fixture.engine.synchronize()
        #expect(try await fixture.pending().isEmpty)
        await #expect(throws: VikunjaError.notFound) { try await fixture.tasks.fetchTask(id: 10) }
    }

    @Test
    func `a task disappearing after pull is retained when its update drains`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.engine.synchronize()
        var task = try await fixture.tasks.fetchTask(id: 10)
        task.title = "Mine"
        _ = try await fixture.tasks.update(task)
        fixture.network.tasks = []
        try await fixture.engine.drainTaskMutations(onlyTaskID: 10)
        #expect(try await fixture.pending().first?.unavailableTaskChanges == [.title("Mine")])
        #expect(fixture.network.updatedTasks.isEmpty)
    }

    @Test
    func `keeping the server values drops the edit without sending it`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, conflict) = try await fixture.conflict()

        let changed = try await fixture.resolver.resolveConflict(
            operationID: id, seen: conflict, choices: [.title: .server, .priority: .server],
        )
        try await fixture.engine.drainTaskMutations()

        #expect(changed == nil)
        #expect(fixture.network.updatedTasks.isEmpty)
        #expect(try await fixture.pending().isEmpty)
        let cached = try await fixture.tasks.fetchTask(id: 10)
        #expect(cached.title == "Theirs")
        #expect(cached.priority == .low)
    }

    @Test
    func `keeping the local values shows them at once and sends them`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, conflict) = try await fixture.conflict()

        _ = try await fixture.resolver.resolveConflict(
            operationID: id, seen: conflict, choices: [.title: .local, .priority: .local],
        )

        let shown = try await fixture.tasks.fetchTask(id: 10)
        #expect(shown.title == "Mine")
        #expect(shown.priority == .high)
        let waiting = try await fixture.pending()
        #expect(waiting.count == 1)
        #expect(waiting.first?.needsConflictResolution == false)

        try await fixture.engine.drainTaskMutations()

        #expect(fixture.network.tasks[0].title == "Mine")
        #expect(fixture.network.tasks[0].priority == .high)
        #expect(try await fixture.pending().isEmpty)
    }

    @Test
    func `a mixed choice sends only the kept local value`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, conflict) = try await fixture.conflict()

        _ = try await fixture.resolver.resolveConflict(
            operationID: id, seen: conflict, choices: [.title: .local, .priority: .server],
        )
        try await fixture.engine.drainTaskMutations()

        #expect(fixture.network.tasks[0].title == "Mine")
        #expect(fixture.network.tasks[0].priority == .low)
        #expect(try await fixture.pending().isEmpty)
        let cached = try await fixture.tasks.fetchTask(id: 10)
        #expect(cached.title == "Mine")
        #expect(cached.priority == .low)
    }

    @Test
    func `a field left undecided keeps the conflict`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, conflict) = try await fixture.conflict()

        _ = try await fixture.resolver.resolveConflict(operationID: id, seen: conflict, choices: [.title: .server])

        let remaining = try #require(try await fixture.resolver.conflict(operationID: id))
        #expect(remaining.conflictingFields == [.priority])
        #expect(try await fixture.pending().first?.needsConflictResolution == true)
    }

    @Test
    func `a server change after the conflict was read is reviewed again`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, seen) = try await fixture.conflict()
        fixture.network.tasks[0].title = "Theirs again"

        let refreshed = try #require(try await fixture.resolver.refreshConflict(operationID: id))
        let changed = try await fixture.resolver.resolveConflict(
            operationID: id, seen: seen, choices: [.title: .server, .priority: .server],
        )

        #expect(refreshed.server.title == "Theirs again")
        #expect(changed == refreshed)
        #expect(try await fixture.pending().first?.needsConflictResolution == true)
    }

    @Test
    func `a conflict that is already gone resolves to nothing`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, conflict) = try await fixture.conflict()
        fixture.network.tasks[0].title = "Mine"
        fixture.network.tasks[0].priority = .high

        #expect(try await fixture.resolver.refreshConflict(operationID: id) == nil)
        let changed = try await fixture.resolver.resolveConflict(
            operationID: id, seen: conflict, choices: [.title: .server],
        )

        #expect(changed == nil)
        #expect(try await fixture.pending().isEmpty)
    }

    @Test(arguments: [TaskConflictSide.local, .server])
    func `a bulk due date conflict follows the choice`(_ side: TaskConflictSide) async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.engine.synchronize()
        let mine = Date(timeIntervalSince1970: 5000)
        let theirs = Date(timeIntervalSince1970: 7000)
        _ = try await fixture.tasks.setDueDate(taskIDs: [10], dueDate: mine)
        fixture.network.tasks[0].dueDate = theirs
        try await fixture.engine.drainTaskMutations()
        let id = try #require(try await fixture.pending().first { $0.needsConflictResolution }?.id)
        let conflict = try #require(try await fixture.resolver.conflict(operationID: id))

        _ = try await fixture.resolver.resolveConflict(operationID: id, seen: conflict, choices: [.dueDate: side])
        try await fixture.engine.drainTaskMutations()

        let expected = side == .local ? mine : theirs
        #expect(fixture.network.tasks[0].dueDate == expected)
        #expect(fixture.network.bulkUpdateCalls.count == (side == .local ? 1 : 0))
        #expect(try await fixture.tasks.fetchTask(id: 10).dueDate == expected)
        #expect(try await fixture.pending().isEmpty)
    }

    @Test
    func `observing a task follows its conflict until it is resolved`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, conflict) = try await fixture.conflict()
        var updates = await fixture.resolver.observeConflict(taskID: .remote(10)).makeAsyncIterator()

        let first = try await updates.next()
        _ = try await fixture.resolver.resolveConflict(
            operationID: id, seen: conflict, choices: [.title: .server, .priority: .server],
        )
        let afterResolving = try await updates.next()

        #expect(first == .some(TaskConflictReference(operationID: id, conflict: conflict)))
        #expect(afterResolving == .some(nil))
        let otherTask = await fixture.resolver.observeConflict(taskID: .remote(99))
        #expect(try await otherTask.first { _ in true } == .some(nil))
    }
}

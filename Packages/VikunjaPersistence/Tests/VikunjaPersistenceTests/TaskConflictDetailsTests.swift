import Foundation
import Testing
import VikunjaCore
@testable import VikunjaPersistence

/// A conflict caches the server version on the task row, keeps the person's
/// unresolved edit in the queue, and exposes both for a resolution UI.
struct TaskConflictDetailsTests {
    private struct Fixture {
        let directory: URL
        let store: LocalStore
        let accountID: UUID
        let engine: SyncEngine
        let tasks: OfflineTaskRepository
        let network: FakeTaskRepository

        init() throws {
            self.directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            self.store = try LocalStore(directory: directory)
            self.accountID = UUID()
            let projects = FakeProjectRepository()
            projects.projects = [Project(id: 1, title: "Inbox"), Project(id: 2, title: "Elsewhere")]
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
        }

        func edit(_ change: (inout VikunjaTask) -> Void) async throws {
            var task = try await tasks.fetchTask(id: 10)
            change(&task)
            _ = try await tasks.update(task)
        }

        func conflictID() async throws -> Int64 {
            let operations = try await store.pendingSyncOperations(accountID: accountID)
            return try #require(operations.first { $0.needsConflictResolution }?.id)
        }
    }

    @Test
    func `a conflict caches the server task even when the follow-up pull fails`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.engine.synchronize()
        try await fixture.edit {
            $0.title = "Mine"
            $0.priority = .high
        }
        fixture.network.tasks[0].title = "Theirs"
        fixture.network.tasks[0].description = "Server notes"
        fixture.network.fetchErrorsByProjectID[1] = VikunjaError.network("pull failed")

        try await fixture.engine.drainTaskMutations()

        let cached = try await fixture.tasks.fetchTask(id: 10)
        #expect(cached.title == "Theirs")
        #expect(cached.description == "Server notes")
        #expect(cached.priority == .unset)
        let id = try await fixture.conflictID()
        let conflict = try #require(try await fixture.store.taskConflict(operationID: id, accountID: fixture.accountID))
        #expect(conflict.taskID == .remote(10))
        #expect(conflict.conflictingFields == [.title])
        #expect(conflict.change(for: .priority) == .local)
        #expect(conflict.change(for: .description) == .server)
        #expect(conflict.change(for: .dueDate) == .unchanged)
        #expect(conflict.base.title == "Original")
        #expect(conflict.local.title == "Mine")
        #expect(conflict.local.priority == .high)
        #expect(conflict.server.title == "Theirs")
        #expect(conflict.server.description == "Server notes")
        #expect(conflict.server.project == TaskConflictProject(id: .remote(1), title: "Inbox"))
    }

    @Test
    func `editing a conflicted task keeps the unresolved edit`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.engine.synchronize()
        try await fixture.edit { $0.title = "Mine" }
        fixture.network.tasks[0].title = "Theirs"
        try await fixture.engine.drainTaskMutations()
        let id = try await fixture.conflictID()

        try await fixture.edit { $0.description = "Edited after the conflict" }
        try await fixture.engine.drainTaskMutations()

        let sent = try #require(fixture.network.updatedTasks.last)
        #expect(fixture.network.updatedTasks.count == 1)
        #expect(sent.title == "Theirs")
        #expect(sent.description == "Edited after the conflict")
        let operations = try await fixture.store.pendingSyncOperations(accountID: fixture.accountID)
        #expect(operations.map(\.id) == [id])
        #expect(operations.first?.needsConflictResolution == true)
        let cached = try await fixture.tasks.fetchTask(id: 10)
        #expect(cached.description == "Edited after the conflict")
        let conflict = try #require(try await fixture.store.taskConflict(operationID: id, accountID: fixture.accountID))
        #expect(conflict.conflictingFields == [.title])
        #expect(conflict.local.title == "Mine")
        #expect(conflict.server.title == "Theirs")
        #expect(conflict.server.description == "Edited after the conflict")
    }

    @Test
    func `the server version comes from the newer edit's base while it is queued`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.engine.synchronize()
        try await fixture.edit { $0.title = "Mine" }
        fixture.network.tasks[0].title = "Theirs"
        try await fixture.engine.drainTaskMutations()
        let id = try await fixture.conflictID()

        // Offline: the newer edit changes the conflicted field locally.
        try await fixture.edit { $0.title = "Newer" }

        let conflict = try #require(try await fixture.store.taskConflict(operationID: id, accountID: fixture.accountID))
        #expect(conflict.server.title == "Theirs")
        #expect(conflict.local.title == "Mine")
        #expect(conflict.conflictingFields == [.title])
    }

    @Test
    func `a bulk due date conflict caches the server task and exposes its detail`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.engine.synchronize()
        let mine = Date(timeIntervalSince1970: 5000)
        let theirs = Date(timeIntervalSince1970: 7000)
        _ = try await fixture.tasks.setDueDate(taskIDs: [10], dueDate: mine)
        fixture.network.tasks[0].dueDate = theirs
        fixture.network.fetchErrorsByProjectID[1] = VikunjaError.network("pull failed")

        try await fixture.engine.drainTaskMutations()

        #expect(fixture.network.bulkUpdateCalls.isEmpty)
        #expect(try await fixture.tasks.fetchTask(id: 10).dueDate == theirs)
        let id = try await fixture.conflictID()
        let conflict = try #require(try await fixture.store.taskConflict(operationID: id, accountID: fixture.accountID))
        #expect(conflict.conflictingFields == [.dueDate])
        #expect(conflict.base.dueDate == nil)
        #expect(conflict.local.dueDate == mine)
        #expect(conflict.server.dueDate == theirs)
    }

    @Test
    func `only a conflicted task edit of the account has a conflict detail`() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.engine.synchronize()
        try await fixture.edit { $0.title = "Mine" }
        let pending = try #require(try await fixture.store.pendingSyncOperations(accountID: fixture.accountID).first)
        #expect(try await fixture.store.taskConflict(operationID: pending.id, accountID: fixture.accountID) == nil)

        fixture.network.tasks[0].title = "Theirs"
        try await fixture.engine.drainTaskMutations()
        let id = try await fixture.conflictID()
        #expect(try await fixture.store.taskConflict(operationID: id, accountID: UUID()) == nil)
        #expect(try await fixture.store.taskConflict(operationID: id + 100, accountID: fixture.accountID) == nil)
    }
}

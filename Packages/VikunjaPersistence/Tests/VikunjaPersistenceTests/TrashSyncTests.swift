import Foundation
import GRDB
import Testing
import VikunjaCore
@testable import VikunjaPersistence

private struct TrashCapabilities: CapabilityProvider {
    var hasTrash = true

    func serverInfo() async throws -> VikunjaServerInfo {
        throw VikunjaError.offline
    }

    func supports(_ feature: VikunjaFeature) async -> Bool {
        feature == .trash && hasTrash
    }
}

/// Holds what was deleted from the fake server and puts it back on restore.
private final class FakeTrashRepository: TrashRepositoryProtocol, @unchecked Sendable {
    let taskServer: FakeTaskRepository
    let projectServer: FakeProjectRepository
    var tasks: [VikunjaTask] = []
    /// Restored together, like a project and its sub-projects.
    var projects: [Project] = []
    var restoreError: Error?
    private(set) var restoredTaskIDs: [EntityID] = []
    private(set) var restoredProjectIDs: [EntityID] = []

    init(taskServer: FakeTaskRepository, projectServer: FakeProjectRepository) {
        self.taskServer = taskServer
        self.projectServer = projectServer
    }

    func fetchTrashedTasks() async throws -> [TrashedTask] {
        []
    }

    func fetchTrashedProjects() async throws -> [TrashedProject] {
        []
    }

    func restoreTask(id: EntityID) async throws {
        restoredTaskIDs.append(id)
        if let restoreError {
            throw restoreError
        }
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { throw VikunjaError.notFound }
        taskServer.tasks.append(tasks.remove(at: index))
    }

    func restoreProject(id: EntityID) async throws {
        restoredProjectIDs.append(id)
        if let restoreError {
            throw restoreError
        }
        guard projects.contains(where: { $0.id == id }) else { throw VikunjaError.notFound }
        projectServer.projects += projects
        projects = []
    }
}

struct TrashSyncTests {
    private struct Fixture {
        let accountID = UUID()
        let store: LocalStore
        let projectServer = FakeProjectRepository()
        let taskServer = FakeTaskRepository()
        let commentServer = FakeTaskCommentRepository()
        let trashServer: FakeTrashRepository
        let engine: SyncEngine
        let tasks: OfflineTaskRepository
        let projects: OfflineProjectRepository
        let comments: OfflineTaskCommentRepository
        let trash: OfflineTrashRepository

        /// Starts with project 1 (sub-project 2) and project 3, and task 10 in
        /// project 1, already synced.
        init(hasTrash: Bool = true) async throws {
            self.store = try LocalStore(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString))
            projectServer.projects = [
                Project(id: 1, title: "Home"),
                Project(id: 2, title: "Garden", parentProjectID: 1),
                Project(id: 3, title: "Work"),
            ]
            taskServer.tasks = [VikunjaTask(id: 10, title: "Buy milk", projectID: 1)]
            self.trashServer = FakeTrashRepository(taskServer: taskServer, projectServer: projectServer)
            self.engine = SyncEngine(
                localStore: store, projectRepository: projectServer, labelRepository: FakeLabelRepository(),
                taskRepository: taskServer, relationRepository: FakeTaskRelationRepository(),
                commentRepository: commentServer, trashRepository: trashServer, accountID: accountID,
                capabilityProvider: TrashCapabilities(hasTrash: hasTrash),
            )
            let requester = NoopKanbanSyncRequester()
            self.tasks = OfflineTaskRepository(localStore: store, accountID: accountID, syncRequester: requester)
            self.projects = OfflineProjectRepository(localStore: store, accountID: accountID, syncRequester: requester)
            self.comments = OfflineTaskCommentRepository(
                localStore: store, accountID: accountID, syncRequester: requester,
            )
            self.trash = OfflineTrashRepository(localStore: store, accountID: accountID, syncRequester: requester)
            try await engine.synchronize()
        }

        func queue() async throws -> [MutationQueueRecord] {
            try await store.read { db in try MutationQueueRecord.fetchAll(db) }
        }

        func title(ofTask id: EntityID) async throws -> String {
            try await tasks.fetchTask(id: id).title
        }

        func renameTask(to title: String) async throws {
            var task = try await tasks.fetchTask(id: 10)
            task.title = title
            _ = try await tasks.update(task)
        }

        /// Deletes task 10 and lets the server confirm it.
        func trashTask() async throws {
            let task = try #require(taskServer.tasks.first { $0.id == 10 })
            _ = try await trash.deleteTask(id: 10)
            try await engine.synchronize()
            trashServer.tasks = [task]
        }
    }

    // MARK: - Tasks

    @Test
    func `undoing a deletion that was never sent brings back the task and its edits`() async throws {
        let fixture = try await Fixture()
        try await fixture.renameTask(to: "Buy oat milk")
        _ = try await fixture.comments.addComment("Two bottles", toTask: 10)

        let item = try await fixture.trash.deleteTask(id: 10)
        #expect(item == .task(remoteID: 10))
        await #expect(throws: VikunjaError.notFound) { try await fixture.tasks.fetchTask(id: 10) }

        try await fixture.trash.restore(#require(item))
        #expect(try await fixture.title(ofTask: 10) == "Buy oat milk")
        #expect(try await fixture.queue().allSatisfy { $0.operation != .delete && $0.operation != .restore })

        try await fixture.engine.synchronize()
        #expect(fixture.taskServer.deletedIDs.isEmpty)
        #expect(fixture.trashServer.restoredTaskIDs.isEmpty)
        #expect(fixture.taskServer.tasks.first?.title == "Buy oat milk")
        #expect(fixture.commentServer.addedComments.map(\.text) == ["Two bottles"])
    }

    @Test
    func `edits and comments reach the server before the deletion`() async throws {
        let fixture = try await Fixture()
        try await fixture.renameTask(to: "Buy oat milk")
        _ = try await fixture.comments.addComment("Two bottles", toTask: 10)
        _ = try await fixture.trash.deleteTask(id: 10)
        let (tasks, comments) = (fixture.taskServer, fixture.commentServer)
        comments.onAddComment = { #expect(tasks.deletedIDs.isEmpty) }

        try await fixture.engine.synchronize()

        #expect(tasks.updatedTasks.map(\.title) == ["Buy oat milk"])
        #expect(comments.addedComments.count == 1)
        #expect(tasks.deletedIDs == [10])
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `without a trash the deletion drops queued work instead of uploading it`() async throws {
        let fixture = try await Fixture(hasTrash: false)
        try await fixture.renameTask(to: "Buy oat milk")
        _ = try await fixture.comments.addComment("Two bottles", toTask: 10)
        _ = try await fixture.trash.deleteTask(id: 10)

        try await fixture.engine.synchronize()

        #expect(fixture.taskServer.updatedTasks.isEmpty)
        #expect(fixture.commentServer.addedComments.isEmpty)
        #expect(fixture.taskServer.deletedIDs == [10])
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `restoring a confirmed deletion caches the task again`() async throws {
        let fixture = try await Fixture()
        try await fixture.trashTask()
        await #expect(throws: VikunjaError.notFound) { try await fixture.tasks.fetchTask(id: 10) }

        try await fixture.trash.restore(.task(remoteID: 10))
        try await fixture.engine.synchronize()

        #expect(fixture.trashServer.restoredTaskIDs == [10])
        #expect(try await fixture.title(ofTask: 10) == "Buy milk")
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `undoing while the deletion is in flight keeps the task and restores it`() async throws {
        let fixture = try await Fixture()
        let task = try #require(fixture.taskServer.tasks.first)
        let (trash, trashServer) = (fixture.trash, fixture.trashServer)
        fixture.taskServer.beforeDeleteResponse = {
            trashServer.tasks = [task]
            try await trash.restore(.task(remoteID: 10))
        }
        _ = try await trash.deleteTask(id: 10)

        await #expect(throws: SyncIncompleteError.self) { try await fixture.engine.synchronize() }
        #expect(try await fixture.title(ofTask: 10) == "Buy milk")

        try await fixture.renameTask(to: "Buy oat milk")
        try await fixture.engine.synchronize()
        #expect(trashServer.restoredTaskIDs == [10])
        #expect(fixture.taskServer.tasks.map(\.title) == ["Buy oat milk"])
        #expect(try await fixture.title(ofTask: 10) == "Buy oat milk")
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `edits wait for a restore that failed instead of being retired`() async throws {
        let fixture = try await Fixture()
        fixture.taskServer.deleteError = VikunjaError.timeout
        _ = try await fixture.trash.deleteTask(id: 10)
        await #expect(throws: SyncIncompleteError.self) { try await fixture.engine.synchronize() }

        // The timed out deletion did reach the server.
        fixture.trashServer.tasks = fixture.taskServer.tasks
        fixture.taskServer.tasks = []
        fixture.trashServer.restoreError = VikunjaError.server(message: "Oops", statusCode: 500)
        try await fixture.trash.restore(.task(remoteID: 10))
        try await fixture.renameTask(to: "Buy oat milk")
        await #expect(throws: SyncIncompleteError.self) { try await fixture.engine.synchronize() }
        #expect(try await fixture.queue().map(\.operation) == [.restore, .update])
        #expect(try await fixture.title(ofTask: 10) == "Buy oat milk")

        fixture.trashServer.restoreError = nil
        try await fixture.engine.synchronize()
        #expect(fixture.taskServer.tasks.map(\.title) == ["Buy oat milk"])
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `deleting again before the restore is sent deletes the task`() async throws {
        let fixture = try await Fixture()
        fixture.taskServer.deleteError = VikunjaError.timeout
        _ = try await fixture.trash.deleteTask(id: 10)
        await #expect(throws: SyncIncompleteError.self) { try await fixture.engine.synchronize() }
        try await fixture.trash.restore(.task(remoteID: 10))

        _ = try await fixture.trash.deleteTask(id: 10)
        fixture.taskServer.deleteError = nil
        try await fixture.engine.synchronize()

        #expect(fixture.trashServer.restoredTaskIDs.isEmpty)
        #expect(fixture.taskServer.deletedIDs == [10])
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `restoring a task the server purged leaves nothing queued`() async throws {
        let fixture = try await Fixture()
        try await fixture.trashTask()
        fixture.trashServer.tasks = []

        try await fixture.trash.restore(.task(remoteID: 10))
        try await fixture.engine.synchronize()

        #expect(try await fixture.queue().isEmpty)
        await #expect(throws: VikunjaError.notFound) { try await fixture.tasks.fetchTask(id: 10) }
    }

    @Test
    func `a rejected restore stays visible with its reason`() async throws {
        let fixture = try await Fixture()
        try await fixture.trashTask()
        fixture.trashServer.restoreError = VikunjaError.missingTokenPermission

        try await fixture.trash.restore(.task(remoteID: 10))
        await #expect(throws: SyncIncompleteError.self) { try await fixture.engine.synchronize() }

        let accountID = fixture.accountID
        let operation = try #require(try await fixture.store.read { db in
            try PendingSyncOperationsReader.operations(accountID: accountID, db: db)
        }.first)
        #expect(operation.action == .restore)
        #expect(operation.failureMessage == VikunjaError.missingTokenPermission.displayMessage)
    }

    @Test
    func `deleting a task that was never uploaded can't be undone`() async throws {
        let fixture = try await Fixture()
        let task = try await fixture.tasks.create(VikunjaTask(id: .local(UUID()), title: "Draft", projectID: 1))

        #expect(try await fixture.trash.deleteTask(id: task.id) == nil)
        #expect(try await fixture.queue().isEmpty)
    }

    // MARK: - Projects

    @Test
    func `undoing a project deletion that was never sent brings back its contents and edits`() async throws {
        let fixture = try await Fixture()
        try await fixture.renameTask(to: "Buy oat milk")
        _ = try await fixture.projects.update(Project(id: 2, title: "Yard", parentProjectID: 1))

        let item = try await fixture.trash.deleteProject(id: 1)
        #expect(item == .project(remoteID: 1))
        #expect(try await fixture.projects.fetchProjects().map(\.id) == [3])

        try await fixture.trash.restore(#require(item))
        try await fixture.engine.synchronize()

        #expect(fixture.projectServer.deletedIDs.isEmpty)
        #expect(Set(fixture.projectServer.projects.map(\.title)) == ["Home", "Yard", "Work"])
        #expect(fixture.taskServer.tasks.map(\.title) == ["Buy oat milk"])
    }

    @Test
    func `work inside a project reaches the server before its deletion`() async throws {
        let fixture = try await Fixture()
        let (projects, tasks, comments) = (fixture.projectServer, fixture.taskServer, fixture.commentServer)
        try await fixture.renameTask(to: "Buy oat milk")
        _ = try await fixture.comments.addComment("Two bottles", toTask: 10)
        _ = try await fixture.projects.create(Project(id: .local(UUID()), title: "Pond", parentProjectID: 2))
        projects.beforeDeleteResponse = {
            #expect(tasks.updatedTasks.count == 1)
            #expect(comments.addedComments.count == 1)
            #expect(projects.createdProjects.count == 1)
        }

        _ = try await fixture.trash.deleteProject(id: 1)
        try await fixture.engine.synchronize()

        #expect(projects.deletedIDs == [1])
        #expect(try await fixture.queue().isEmpty)
        #expect(try await fixture.projects.fetchProjects().map(\.id) == [3])
    }

    @Test
    func `without a trash a project deletion drops the work queued inside it`() async throws {
        let fixture = try await Fixture(hasTrash: false)
        try await fixture.renameTask(to: "Buy oat milk")
        _ = try await fixture.projects.update(Project(id: 2, title: "Yard", parentProjectID: 1))

        _ = try await fixture.trash.deleteProject(id: 1)
        try await fixture.engine.synchronize()

        #expect(fixture.projectServer.updatedProjects.isEmpty)
        #expect(fixture.taskServer.updatedTasks.isEmpty)
        #expect(fixture.projectServer.deletedIDs == [1])
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `restoring a project brings back its sub-projects and tasks in the same pass`() async throws {
        let fixture = try await Fixture()
        let trashed = fixture.projectServer.projects.filter { $0.id != 3 }
        _ = try await fixture.trash.deleteProject(id: 1)
        try await fixture.engine.synchronize()
        #expect(try await fixture.projects.fetchProjects().map(\.id) == [3])
        fixture.trashServer.projects = trashed

        try await fixture.trash.restore(.project(remoteID: 1))
        try await fixture.engine.synchronize()

        #expect(try await Set(fixture.projects.fetchProjects().map(\.id)) == [1, 2, 3])
        #expect(try await fixture.projects.fetchProject(id: 2).parentProjectID == 1)
        #expect(try await fixture.title(ofTask: 10) == "Buy milk")
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `a project waiting to be restored keeps its tasks and their edits`() async throws {
        let fixture = try await Fixture()
        fixture.projectServer.deleteError = VikunjaError.timeout
        _ = try await fixture.trash.deleteProject(id: 1)
        await #expect(throws: SyncIncompleteError.self) { try await fixture.engine.synchronize() }

        // The timed out deletion did reach the server, which now answers as if
        // the project and its tasks didn't exist.
        fixture.trashServer.projects = fixture.projectServer.projects.filter { $0.id != 3 }
        fixture.projectServer.projects.removeAll { $0.id != 3 }
        let serverTasks = fixture.taskServer.tasks
        fixture.taskServer.tasks = []
        fixture.taskServer.fetchErrorsByProjectID = [1: VikunjaError.notFound, 2: VikunjaError.notFound]
        fixture.trashServer.restoreError = VikunjaError.timeout
        try await fixture.trash.restore(.project(remoteID: 1))
        try await fixture.renameTask(to: "Buy oat milk")
        await #expect(throws: SyncIncompleteError.self) { try await fixture.engine.synchronize() }

        #expect(try await Set(fixture.projects.fetchProjects().map(\.id)) == [1, 2, 3])
        #expect(try await fixture.projects.fetchProject(id: 2).parentProjectID == 1)
        #expect(try await fixture.title(ofTask: 10) == "Buy oat milk")
        #expect(try await fixture.queue().map(\.operation) == [.restore, .update])

        fixture.trashServer.restoreError = nil
        fixture.taskServer.fetchErrorsByProjectID = [:]
        fixture.taskServer.tasks = serverTasks
        try await fixture.engine.synchronize()
        #expect(fixture.taskServer.tasks.map(\.title) == ["Buy oat milk"])
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `undoing while the project deletion is in flight keeps its contents`() async throws {
        let fixture = try await Fixture()
        let (trash, trashServer) = (fixture.trash, fixture.trashServer)
        let trashed = fixture.projectServer.projects.filter { $0.id != 3 }
        fixture.projectServer.beforeDeleteResponse = {
            trashServer.projects = trashed
            try await trash.restore(.project(remoteID: 1))
        }
        _ = try await trash.deleteProject(id: 1)

        await #expect(throws: SyncIncompleteError.self) { try await fixture.engine.synchronize() }
        #expect(try await fixture.title(ofTask: 10) == "Buy milk")

        try await fixture.engine.synchronize()
        #expect(trashServer.restoredProjectIDs == [1])
        #expect(try await Set(fixture.projects.fetchProjects().map(\.id)) == [1, 2, 3])
        #expect(try await fixture.queue().isEmpty)
    }
}

import Foundation
import Testing
import VikunjaCore
@testable import VikunjaPersistence

struct LinkedTaskTests {
    private struct Fixture {
        let repository: OfflineTaskRepository
        let engine: SyncEngine
        let network: FakeTaskRepository
    }

    private func makeFixture(tasks: [VikunjaTask]) async throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LocalStore(directory: directory)
        let accountID = UUID()
        let projects = FakeProjectRepository()
        projects.projects = [Project(id: 1, title: "Viku"), Project(id: 2, title: "Home")]
        let network = FakeTaskRepository()
        network.tasks = tasks
        let engine = SyncEngine(
            localStore: store, projectRepository: projects, labelRepository: FakeLabelRepository(),
            taskRepository: network, relationRepository: FakeTaskRelationRepository(), accountID: accountID,
        )
        try await engine.pullProjects()
        try await engine.pullTasks()
        let repository = OfflineTaskRepository(
            localStore: store, accountID: accountID, syncRequester: NoopKanbanSyncRequester(),
        )
        return Fixture(repository: repository, engine: engine, network: network)
    }

    private static let synced = VikunjaTask(
        id: 10, title: "Validate sign in", isDone: true, projectID: 1, identifier: "VIKU-367",
    )

    @Test
    func `reads synced tasks and leaves out unknown ones`() async throws {
        let fixture = try await makeFixture(tasks: [Self.synced])

        #expect(try await fixture.repository.linkedTasks(ids: [10, 99]) == [
            10: LinkedTask(id: 10, identifier: "VIKU-367", title: "Validate sign in", isDone: true, projectID: 1),
        ])
        #expect(try await fixture.repository.linkedTasks(ids: []).isEmpty)
    }

    @Test
    func `leaves out a task deleted on this device before the deletion syncs`() async throws {
        let fixture = try await makeFixture(tasks: [Self.synced])
        try await fixture.repository.delete(id: 10)

        #expect(try await fixture.repository.linkedTasks(ids: [10]).isEmpty)
    }

    @Test
    func `a sync refreshes the identifier`() async throws {
        let fixture = try await makeFixture(tasks: [Self.synced])
        fixture.network.tasks[0].identifier = "APP-367"
        try await fixture.engine.pullTasks()

        #expect(try await fixture.repository.fetchTask(id: 10).identifier == "APP-367")
    }

    @Test
    func `moving a task drops the old project's identifier until the server assigns one`() async throws {
        let fixture = try await makeFixture(tasks: [Self.synced])
        var task = try await fixture.repository.fetchTask(id: 10)
        task.title = "Renamed"
        #expect(try await fixture.repository.update(task).identifier == "VIKU-367")

        task.projectID = 2
        #expect(try await fixture.repository.update(task).identifier == nil)

        // The server still has the task in its old project.
        try await fixture.engine.pullTasks()
        #expect(try await fixture.repository.fetchTask(id: 10).identifier == nil)
    }
}

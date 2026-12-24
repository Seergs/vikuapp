import Foundation
import Testing
import VikunjaCore
@testable import VikunjaPersistence

struct ProjectEditMergeTests {
    private struct Fixture {
        let repository: OfflineProjectRepository
        let engine: SyncEngine
        let remote: FakeProjectRepository
        let store: LocalStore

        func queue() async throws -> [MutationQueueRecord] {
            try await store.read { db in try MutationQueueRecord.fetchAll(db) }
        }

        func sync() async throws {
            try await engine.pullProjects()
            try await engine.drainProjectMutations()
        }

        /// Another device's change, which always bumps the server timestamp.
        func editOnServer(_ change: (inout Project) -> Void) throws {
            let index = try #require(remote.projects.firstIndex { $0.id == 1 })
            change(&remote.projects[index])
            remote.projects[index].updated = Date(timeIntervalSince1970: 5000)
        }

        func editLocally(
            title: String = "Groceries", hexColor: String = "0000ff", parent: EntityID? = nil,
        ) async throws {
            _ = try await repository.editProject(id: 1, title: title, hexColor: hexColor, parentProjectID: parent)
        }
    }

    /// Two synced top-level projects, with the first one ready to edit.
    private func fixture() async throws -> Fixture {
        let accountID = UUID()
        let store = try LocalStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString))
        let remote = FakeProjectRepository()
        let updated = Date(timeIntervalSince1970: 1000)
        remote.projects = [
            Project(
                id: 1, title: "Groceries", description: "Weekly", position: 10,
                hexColor: "0000ff", updated: updated,
            ),
            Project(id: 2, title: "Home", position: 20, updated: updated),
        ]
        let engine = SyncEngine(
            localStore: store, projectRepository: remote, labelRepository: FakeLabelRepository(),
            taskRepository: FakeTaskRepository(), relationRepository: FakeTaskRelationRepository(),
            accountID: accountID,
        )
        try await engine.pullProjects()
        let repository = OfflineProjectRepository(
            localStore: store, accountID: accountID, syncRequester: NoopKanbanSyncRequester(),
        )
        return Fixture(repository: repository, engine: engine, remote: remote, store: store)
    }

    @Test
    func `a newer server timestamp alone does not block an edit`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "Renamed")
        try fixture.editOnServer { _ in }

        try await fixture.sync()

        #expect(fixture.remote.updatedProjects.map(\.title) == ["Renamed"])
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `edits to different fields are both kept`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "Renamed")
        try fixture.editOnServer {
            $0.hexColor = "ff0000"
            $0.description = "Edited on the web"
            $0.isFavorite = true
            $0.parentProjectID = 2
        }

        try await fixture.sync()

        let pushed = try #require(fixture.remote.updatedProjects.first)
        let cached = try await fixture.repository.fetchProject(id: 1)
        for project in [pushed, cached] {
            #expect(project.title == "Renamed")
            #expect(project.hexColor == "ff0000")
            #expect(project.description == "Edited on the web")
            #expect(project.isFavorite)
            #expect(project.parentProjectID == 2)
        }
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `the local value wins when both sides change the same field`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "Mine")
        try fixture.editOnServer { $0.title = "Theirs" }

        try await fixture.sync()

        #expect(fixture.remote.projects.first?.title == "Mine")
        #expect(try await fixture.repository.fetchProject(id: 1).title == "Mine")
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `a pull between two local edits does not hide the server change`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "First")
        try fixture.editOnServer { $0.hexColor = "ff0000" }
        try await fixture.engine.pullProjects()
        try await fixture.editLocally(title: "Second")

        try await fixture.sync()

        #expect(fixture.remote.updatedProjects.map(\.title) == ["Second"])
        #expect(fixture.remote.updatedProjects.map(\.hexColor) == ["ff0000"])
    }

    @Test
    func `an edit made during an upload keeps the server values that upload merged`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "First")
        try fixture.editOnServer { $0.hexColor = "ff0000" }
        fixture.remote.beforeUpdateResponse = { try await fixture.editLocally(title: "Second") }

        try await fixture.sync()

        let cached = try await fixture.repository.fetchProject(id: 1)
        #expect(cached.title == "Second")
        #expect(cached.hexColor == "ff0000")
        #expect(try await fixture.queue().count == 1)

        fixture.remote.beforeUpdateResponse = nil
        try await fixture.sync()

        #expect(fixture.remote.projects.first?.title == "Second")
        #expect(fixture.remote.projects.first?.hexColor == "ff0000")
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `nothing is uploaded when the server already holds the edit`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "Same")
        try fixture.editOnServer {
            $0.title = "Same"
            $0.hexColor = "ff0000"
        }

        try await fixture.sync()

        #expect(fixture.remote.updatedProjects.isEmpty)
        #expect(try await fixture.repository.fetchProject(id: 1).hexColor == "ff0000")
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `renaming keeps a server parent this account cannot see`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "Renamed")
        try fixture.editOnServer { $0.parentProjectID = 99 }

        try await fixture.sync()

        #expect(fixture.remote.updatedProjects.map(\.parentProjectID) == [99])
        #expect(try await fixture.queue().isEmpty)
    }

    @Test(arguments: [EntityID.remote(2), nil] as [EntityID?])
    func `moving a project keeps a rename made elsewhere`(newParent: EntityID?) async throws {
        let fixture = try await fixture()
        if newParent == nil {
            try fixture.editOnServer { $0.parentProjectID = 2 }
            try await fixture.engine.pullProjects()
        }
        try await fixture.editLocally(parent: newParent)
        try fixture.editOnServer { $0.title = "Theirs" }

        try await fixture.sync()

        #expect(fixture.remote.updatedProjects.map(\.title) == ["Theirs"])
        #expect(fixture.remote.updatedProjects.map(\.parentProjectID) == [newParent])
        #expect(try await fixture.repository.fetchProject(id: 1).title == "Theirs")
    }

    @Test
    func `losing the connection keeps the edit pending with its baseline`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "Renamed")
        fixture.remote.updateError = VikunjaError.offline
        await #expect(throws: VikunjaError.offline) { try await fixture.engine.drainProjectMutations() }
        #expect(try await fixture.queue().map(\.status) == [.pending])

        fixture.remote.updateError = nil
        try fixture.editOnServer { $0.hexColor = "ff0000" }
        try await fixture.sync()

        #expect(fixture.remote.updatedProjects.map(\.title) == ["Renamed"])
        #expect(fixture.remote.updatedProjects.map(\.hexColor) == ["ff0000"])
    }
}

import Foundation
import Testing
import VikunjaCore
@testable import VikunjaPersistence

struct LabelEditMergeTests {
    private struct Fixture {
        let repository: OfflineLabelRepository
        let engine: SyncEngine
        let remote: FakeLabelRepository
        let store: LocalStore

        func queue() async throws -> [MutationQueueRecord] {
            try await store.read { db in try MutationQueueRecord.fetchAll(db) }
        }

        func cached() async throws -> Label? {
            try await repository.fetchLabels().first { $0.id == 1 }
        }

        func sync() async throws {
            try await engine.pullLabels()
            try await engine.drainLabelMutations()
        }

        func editOnServer(title: String = "Home", hexColor: String = "0000ff") {
            remote.labels[0] = Label(id: 1, title: title, hexColor: hexColor)
        }

        /// Edits the label the way the editor does: on top of its cached values.
        func editLocally(title: String? = nil, hexColor: String? = nil) async throws {
            var label = try #require(try await cached())
            label.title = title ?? label.title
            label.hexColor = hexColor ?? label.hexColor
            _ = try await repository.update(label)
        }
    }

    private func fixture() async throws -> Fixture {
        let accountID = UUID()
        let store = try LocalStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString))
        let remote = FakeLabelRepository()
        remote.labels = [
            Label(id: 1, title: "Home", hexColor: "0000ff"),
            Label(id: 2, title: "Work", hexColor: "00ff00"),
        ]
        let engine = SyncEngine(
            localStore: store, projectRepository: FakeProjectRepository(), labelRepository: remote,
            taskRepository: FakeTaskRepository(), relationRepository: FakeTaskRelationRepository(),
            accountID: accountID,
        )
        try await engine.pullLabels()
        let repository = OfflineLabelRepository(
            localStore: store, accountID: accountID, syncRequester: NoopKanbanSyncRequester(),
        )
        return Fixture(repository: repository, engine: engine, remote: remote, store: store)
    }

    @Test
    func `renaming keeps a color changed elsewhere`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "House")
        fixture.editOnServer(hexColor: "ff0000")

        try await fixture.sync()

        let expected = Label(id: 1, title: "House", hexColor: "ff0000")
        #expect(fixture.remote.updatedLabels == [expected])
        #expect(try await fixture.cached() == expected)
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `recoloring keeps a rename made elsewhere`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(hexColor: "ff0000")
        fixture.editOnServer(title: "House")

        try await fixture.sync()

        let expected = Label(id: 1, title: "House", hexColor: "ff0000")
        #expect(fixture.remote.updatedLabels == [expected])
        #expect(try await fixture.cached() == expected)
    }

    @Test
    func `editing a label keeps the description written elsewhere`() async throws {
        let fixture = try await fixture()
        fixture.remote.labels[0].description = "Only for the house"
        try await fixture.editLocally(title: "House")

        try await fixture.sync()

        #expect(fixture.remote.labels.first?.title == "House")
        #expect(fixture.remote.labels.first?.description == "Only for the house")
    }

    @Test
    func `the local value wins when both sides change the same field`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "Mine")
        fixture.editOnServer(title: "Theirs")

        try await fixture.sync()

        #expect(fixture.remote.labels.first?.title == "Mine")
        #expect(try await fixture.cached()?.title == "Mine")
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `a pull between two local edits does not hide the server change`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "First")
        fixture.editOnServer(hexColor: "ff0000")
        try await fixture.engine.pullLabels()
        try await fixture.editLocally(title: "Second")

        try await fixture.sync()

        #expect(fixture.remote.updatedLabels == [Label(id: 1, title: "Second", hexColor: "ff0000")])
    }

    @Test
    func `an edit made during an upload keeps the server values that upload merged`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "First")
        fixture.editOnServer(hexColor: "ff0000")
        fixture.remote.beforeUpdateResponse = { try await fixture.editLocally(title: "Second") }

        try await fixture.sync()

        let expected = Label(id: 1, title: "Second", hexColor: "ff0000")
        #expect(try await fixture.cached() == expected)
        #expect(try await fixture.queue().count == 1)

        fixture.remote.beforeUpdateResponse = nil
        try await fixture.sync()

        #expect(fixture.remote.labels.first == expected)
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `nothing is uploaded when the server already holds the edit`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "Same")
        fixture.editOnServer(title: "Same", hexColor: "ff0000")

        try await fixture.sync()

        #expect(fixture.remote.updatedLabels.isEmpty)
        #expect(try await fixture.cached() == Label(id: 1, title: "Same", hexColor: "ff0000"))
        #expect(try await fixture.queue().isEmpty)
    }

    @Test
    func `several edits read the server labels once`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "House")
        _ = try await fixture.repository.update(Label(id: 2, title: "Office", hexColor: "00ff00"))
        let callsBefore = fixture.remote.fetchLabelsCallCount

        try await fixture.engine.drainLabelMutations()

        #expect(fixture.remote.fetchLabelsCallCount == callsBefore + 1)
        #expect(fixture.remote.labels.map(\.title) == ["House", "Office"])
    }

    @Test
    func `editing a label deleted elsewhere stays visible as failed`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "House")
        fixture.remote.labels.removeFirst()

        try await fixture.sync()

        #expect(fixture.remote.updatedLabels.isEmpty)
        #expect(try await fixture.queue().map(\.status) == [.failed])
    }

    @Test
    func `losing the connection keeps the edit pending with its baseline`() async throws {
        let fixture = try await fixture()
        try await fixture.editLocally(title: "House")
        fixture.remote.fetchError = VikunjaError.offline
        await #expect(throws: VikunjaError.offline) { try await fixture.engine.drainLabelMutations() }
        #expect(try await fixture.queue().map(\.status) == [.pending])

        fixture.remote.fetchError = nil
        fixture.editOnServer(hexColor: "ff0000")
        try await fixture.sync()

        #expect(fixture.remote.updatedLabels == [Label(id: 1, title: "House", hexColor: "ff0000")])
    }
}

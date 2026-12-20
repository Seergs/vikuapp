import Foundation
import GRDB
import Testing
import VikunjaCore
@testable import VikunjaPersistence

/// Answers attachment uploads so a test can change a task's catalog while a
/// task pull is in flight. Reads are never expected from a sync.
private struct UploadingAttachmentRemote: TaskAttachmentRepositoryProtocol {
    let uploaded: TaskAttachment

    func fetchAttachments(taskID: Int) async throws -> [TaskAttachment] {
        Issue.record("A task pull must not request attachment lists one task at a time")
        return []
    }

    func uploadAttachment(
        data: Data, fileName: String, mimeType: String, toTask taskID: Int,
    ) async throws -> [TaskAttachment] {
        [uploaded]
    }

    func deleteAttachment(_ id: Int, fromTask taskID: Int) async throws {}

    func downloadAttachment(
        _ id: Int, fromTask taskID: Int, previewSize: AttachmentPreviewSize?,
    ) async throws -> Data {
        Data()
    }
}

private actor OfflineReachability: ReachabilityMonitoring {
    var isReachable: Bool {
        false
    }

    func reachabilityRegained() async -> AsyncStream<Void> {
        AsyncStream { _ in }
    }
}

struct TaskAttachmentSyncTests {
    private struct Fixture {
        let directory: URL
        let store: LocalStore
        let accountID: UUID
        let network: FakeTaskRepository
        let engine: SyncEngine
    }

    private func fixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LocalStore(directory: directory)
        let accountID = UUID()
        let projects = FakeProjectRepository()
        projects.projects = [Project(id: 4, title: "Home")]
        let network = FakeTaskRepository()
        let engine = SyncEngine(
            localStore: store, projectRepository: projects, labelRepository: FakeLabelRepository(),
            taskRepository: network, relationRepository: FakeTaskRelationRepository(), accountID: accountID,
        )
        return Fixture(directory: directory, store: store, accountID: accountID, network: network, engine: engine)
    }

    private func attachment(_ id: Int, taskID: Int = 1) -> TaskAttachment {
        TaskAttachment(
            id: id, taskID: taskID, fileName: "quote-\(id).txt", mimeType: "text/plain", sizeBytes: 5,
            created: Date(timeIntervalSince1970: 100), createdBy: User(id: 7, username: "alex"),
        )
    }

    private func task(_ id: Int, title: String = "Task", attachments: [TaskAttachment]?) -> VikunjaTask {
        VikunjaTask(id: .remote(id), title: title, projectID: 4, attachments: attachments)
    }

    private func offlineRepository(_ context: Fixture) -> CachedTaskAttachmentRepository {
        CachedTaskAttachmentRepository(
            localStore: context.store, accountID: context.accountID,
            remote: UploadingAttachmentRemote(uploaded: attachment(99)), reachability: OfflineReachability(),
        )
    }

    @Test
    func `task pull caches reported attachments for offline task details`() async throws {
        let context = try fixture()
        defer { try? FileManager.default.removeItem(at: context.directory) }
        context.network.tasks = [
            task(1, attachments: [attachment(2), attachment(1)]),
            task(2, attachments: nil),
        ]
        try await context.engine.pullProjects()
        try await context.engine.pullTasks()

        let repository = offlineRepository(context)
        let withFiles = try #require(await repository.cachedAttachmentSnapshot(taskID: 1))
        #expect(withFiles.attachments == [attachment(2), attachment(1)])
        #expect(withFiles.lastSuccessfulDownloadAt != nil)
        // A listing reports `null` for a task without attachments: that is a
        // known empty list, not an unknown one.
        let withoutFiles = try #require(await repository.cachedAttachmentSnapshot(taskID: 2))
        #expect(withoutFiles.attachments.isEmpty)
        #expect(withoutFiles.lastSuccessfulDownloadAt != nil)
        await #expect(throws: VikunjaError.offline) { try await repository.fetchAttachments(taskID: 1) }
    }

    @Test
    func `next task pull replaces attachments removed or added on the server`() async throws {
        let context = try fixture()
        defer { try? FileManager.default.removeItem(at: context.directory) }
        context.network.tasks = [task(1, attachments: [attachment(1), attachment(2)])]
        try await context.engine.pullProjects()
        try await context.engine.pullTasks()

        context.network.tasks = [task(1, attachments: [attachment(2), attachment(3)])]
        try await context.engine.pullTasks()

        let snapshot = try #require(await offlineRepository(context).cachedAttachmentSnapshot(taskID: 1))
        #expect(snapshot.attachments == [attachment(2), attachment(3)])
        let rows = try await context.store.read { db in try TaskAttachmentRecord.fetchCount(db) }
        #expect(rows == 2)
    }

    @Test
    func `failed task pull keeps the previous attachment lists`() async throws {
        let context = try fixture()
        defer { try? FileManager.default.removeItem(at: context.directory) }
        context.network.tasks = [task(1, attachments: [attachment(1)])]
        try await context.engine.pullProjects()
        try await context.engine.pullTasks()
        let before = try await offlineRepository(context).cachedAttachmentSnapshot(taskID: 1)

        context.network.tasks = [task(1, attachments: [])]
        context.network.fetchError = VikunjaError.offline
        await #expect(throws: (any Error).self) { try await context.engine.pullTasks() }

        #expect(try await offlineRepository(context).cachedAttachmentSnapshot(taskID: 1) == before)
    }

    @Test
    func `attachment change confirmed during a pull is not overwritten by the older listing`() async throws {
        let context = try fixture()
        defer { try? FileManager.default.removeItem(at: context.directory) }
        context.network.tasks = [task(1, attachments: [attachment(1)])]
        try await context.engine.pullProjects()
        try await context.engine.pullTasks()

        let online = CachedTaskAttachmentRepository(
            localStore: context.store, accountID: context.accountID,
            remote: UploadingAttachmentRemote(uploaded: attachment(99)),
        )
        // The listing was produced before the upload reached the server.
        context.network.tasks = [task(1, attachments: [attachment(1)])]
        context.network.beforeFetchTasksResponse = {
            _ = try await online.uploadAttachment(
                data: Data("quote".utf8), fileName: "quote-99.txt", mimeType: "text/plain", toTask: 1,
            )
        }
        try await context.engine.pullTasks()

        let snapshot = try #require(await offlineRepository(context).cachedAttachmentSnapshot(taskID: 1))
        #expect(snapshot.attachments.map(\.id) == [1, 99])
    }

    @Test
    func `task with a queued edit still refreshes its attachments`() async throws {
        let context = try fixture()
        defer { try? FileManager.default.removeItem(at: context.directory) }
        context.network.tasks = [task(1, title: "Plan the kitchen", attachments: [])]
        try await context.engine.pullProjects()
        try await context.engine.pullTasks()
        let tasks = OfflineTaskRepository(
            localStore: context.store, accountID: context.accountID, syncRequester: NoopKanbanSyncRequester(),
        )
        var edited = try await tasks.fetchTask(id: .remote(1))
        edited.title = "Plan the kitchen today"
        _ = try await tasks.update(edited)

        context.network.tasks = [task(1, title: "Plan the kitchen", attachments: [attachment(1)])]
        try await context.engine.pullTasks()

        #expect(try await tasks.fetchTask(id: .remote(1)).title == "Plan the kitchen today")
        let snapshot = try #require(await offlineRepository(context).cachedAttachmentSnapshot(taskID: 1))
        #expect(snapshot.attachments == [attachment(1)])
    }
}

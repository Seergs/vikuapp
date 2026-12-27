import Foundation
import GRDB
import Testing
import VikunjaCore
@testable import VikunjaPersistence

/// Comment edits are compared with the server before they are sent, and a
/// real collision waits for a person's choice.
struct CommentEditConflictTests {
    private struct EngineTrigger: SyncTriggering {
        let engine: SyncEngine

        func hasInitialSnapshot() async throws -> Bool {
            true
        }

        func prepare() async throws {}
        func refresh(scope: SyncScope) async throws {
            var failure: (any Error)?
            do { try await engine.synchronize() } catch { failure = error }
            if let id = scope.commentTaskID {
                try await engine.pullComments(taskID: id)
            }
            if let failure {
                throw failure
            }
        }
    }

    private struct Fixture {
        let directory: URL
        let store: LocalStore
        let accountID = UUID()
        let engine: SyncEngine
        let tasks = FakeTaskRepository()
        let network = FakeTaskCommentRepository()
        let comments: OfflineTaskCommentRepository
        let resolver: OfflineTaskCommentConflictResolver

        init() async throws {
            self.directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            self.store = try LocalStore(directory: directory)
            let projects = FakeProjectRepository()
            projects.projects = [Project(id: 1, title: "Inbox")]
            tasks.tasks = [VikunjaTask(id: 10, title: "Report", projectID: 1)]
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            network.comments = [TaskComment(
                id: 5, comment: "Original", author: User(id: 1, username: "me"), created: date, updated: date,
            )]
            self.engine = SyncEngine(
                localStore: store, projectRepository: projects, labelRepository: FakeLabelRepository(),
                taskRepository: tasks, relationRepository: FakeTaskRelationRepository(),
                taskBulkUpdateRepository: tasks, commentRepository: network, accountID: accountID,
            )
            self.comments = OfflineTaskCommentRepository(
                localStore: store, accountID: accountID, syncRequester: NoopKanbanSyncRequester(),
            )
            self.resolver = OfflineTaskCommentConflictResolver(
                localStore: store, accountID: accountID, syncTrigger: EngineTrigger(engine: engine),
                syncRequester: NoopKanbanSyncRequester(),
            )
            try await engine.synchronize()
            try await engine.pullComments(taskID: 10)
        }

        func edit(_ text: String) async throws {
            _ = try await comments.updateComment(5, text: text, onTask: 10)
        }

        func drain() async throws {
            try await engine.drainCommentMutations()
        }

        func shown() async throws -> [String] {
            try await comments.fetchComments(taskID: 10).map(\.comment)
        }

        func pending() async throws -> [PendingSyncOperation] {
            try await store.pendingSyncOperations(accountID: accountID)
        }

        /// The person writes "Mine" while the server moves to `text`, or
        /// deletes the comment when it is `nil`.
        func conflict(server text: String?) async throws -> (id: Int64, conflict: TaskCommentConflict) {
            try await edit("Mine")
            if let text {
                network.comments[0].comment = text
            } else {
                network.comments = []
            }
            try await drain()
            let operation = try #require(await pending().first)
            #expect(operation.needsConflictResolution && operation.canResolveCommentConflict)
            #expect(!operation.canResolveTaskConflict)
            return try (operation.id, #require(await resolver.conflict(operationID: operation.id)))
        }
    }

    @Test
    func `an edit is sent when only this device changed the comment`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.edit("Draft")
        try await fixture.engine.pullComments(taskID: 10)
        try await fixture.edit("Mine")
        try await fixture.drain()

        #expect(fixture.network.updatedComments.map(\.text) == ["Mine"])
        #expect(try await fixture.pending().isEmpty)
    }

    @Test
    func `an edit the server already holds is not sent again`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.edit("Mine")
        fixture.network.comments[0].comment = "Mine"
        try await fixture.drain()

        #expect(fixture.network.updatedComments.isEmpty)
        #expect(try await fixture.pending().isEmpty)
        #expect(try await fixture.shown() == ["Mine"])
    }

    @Test
    func `both sides changing the comment keeps both texts and sends nothing`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (_, conflict) = try await fixture.conflict(server: "Theirs")

        #expect(conflict.base == "Original")
        #expect(conflict.local == "Mine")
        #expect(conflict.server == .text("Theirs"))
        #expect(try await fixture.shown() == ["Theirs"])
        await #expect(throws: SyncConflictsPending.self) { try await fixture.engine.synchronize() }
        #expect(fixture.network.updatedComments.isEmpty)
        #expect(fixture.network.comments.map(\.comment) == ["Theirs"])
    }

    @Test
    func `keeping the local text sends it`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, conflict) = try await fixture.conflict(server: "Theirs")

        #expect(try await fixture.resolver.resolveConflict(operationID: id, seen: conflict, keeping: .local) == nil)
        #expect(try await fixture.shown() == ["Mine"])
        try await fixture.drain()

        #expect(fixture.network.comments.map(\.comment) == ["Mine"])
        #expect(try await fixture.pending().isEmpty)
    }

    @Test
    func `keeping the server text drops the edit`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, conflict) = try await fixture.conflict(server: "Theirs")

        #expect(try await fixture.resolver.resolveConflict(operationID: id, seen: conflict, keeping: .server) == nil)
        try await fixture.drain()

        #expect(try await fixture.pending().isEmpty)
        #expect(try await fixture.shown() == ["Theirs"])
        #expect(fixture.network.updatedComments.isEmpty)
    }

    @Test
    func `a choice made on an outdated server text is not applied`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, seen) = try await fixture.conflict(server: "Theirs")
        fixture.network.comments[0].comment = "Newest"
        let refreshed = try await fixture.resolver.refreshConflict(operationID: id)
        #expect(refreshed?.server == .text("Newest"))

        let current = try await fixture.resolver.resolveConflict(operationID: id, seen: seen, keeping: .local)
        #expect(current == refreshed)
        #expect(try await fixture.pending().first?.needsConflictResolution == true)
    }

    @Test
    func `a server change after keeping the local text asks again instead of overwriting`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, conflict) = try await fixture.conflict(server: "Theirs")
        _ = try await fixture.resolver.resolveConflict(operationID: id, seen: conflict, keeping: .local)
        fixture.network.comments[0].comment = "Newest"
        try await fixture.drain()

        #expect(fixture.network.updatedComments.isEmpty)
        let current = try await fixture.resolver.conflict(operationID: id)
        #expect(current?.local == "Mine")
        #expect(current?.server == .text("Newest"))
    }

    @Test(arguments: ["Original", "Mine"])
    func `a conflict the server no longer contradicts settles on download`(server: String) async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, _) = try await fixture.conflict(server: "Theirs")
        fixture.network.comments[0].comment = server

        #expect(try await fixture.resolver.refreshConflict(operationID: id) == nil)
        #expect(try await fixture.pending().isEmpty)
        #expect(fixture.network.comments.map(\.comment) == ["Mine"])
        #expect(try await fixture.shown() == ["Mine"])
    }

    @Test
    func `a comment deleted on the server keeps the text until it is discarded`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, conflict) = try await fixture.conflict(server: nil)
        #expect(conflict.server == .deleted)
        #expect(conflict.local == "Mine")

        try await fixture.engine.pullComments(taskID: 10)
        let reopened = try LocalStore(directory: fixture.directory)
        #expect(try await reopened.pendingSyncOperations(accountID: fixture.accountID).count == 1)
        #expect(try await fixture.shown() == ["Mine"])
        #expect(try await fixture.resolver.resolveConflict(operationID: id, seen: conflict, keeping: .local) != nil)

        #expect(try await fixture.resolver.resolveConflict(operationID: id, seen: conflict, keeping: .server) == nil)
        #expect(try await fixture.shown().isEmpty)
        #expect(try await fixture.pending().isEmpty)
        #expect(fixture.network.updatedComments.isEmpty)
    }

    @Test
    func `deleting a comment the server already deleted sends nothing`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        _ = try await fixture.conflict(server: nil)
        try await fixture.comments.deleteComment(5, fromTask: 10)

        #expect(try await fixture.pending().isEmpty)
        #expect(try await fixture.shown().isEmpty)
    }

    @Test
    func `a comment that changed while its editor was open is not overwritten`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        fixture.network.comments[0].comment = "Theirs"
        try await fixture.engine.pullComments(taskID: 10)
        _ = try await fixture.comments.updateComment(5, text: "Mine", replacing: "Original", onTask: 10)
        try await fixture.drain()

        #expect(fixture.network.updatedComments.isEmpty)
        #expect(try await fixture.pending().first?.canResolveCommentConflict == true)
    }

    @Test(arguments: [true, false])
    func `editing a conflicted comment settles it only from the server text`(sawServerText: Bool) async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, _) = try await fixture.conflict(server: "Theirs")
        _ = try await fixture.comments.updateComment(
            5, text: "Newer", replacing: sawServerText ? "Theirs" : "Mine", onTask: 10,
        )
        try await fixture.drain()

        #expect(fixture.network.updatedComments.map(\.text) == (sawServerText ? ["Newer"] : []))
        #expect(try await fixture.resolver.conflict(operationID: id)?.local == (sawServerText ? nil : "Newer"))
    }

    @Test
    func `an edit queued before starting texts were stored is still sent`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.edit("Mine")
        try await fixture.store.write { db in
            var item = try #require(MutationQueueRecord.fetchAll(db).first)
            let payload = try KanbanLocalMutations.decode(TaskCommentUpdatePayload.self, item: item)
            item.payload = "{\"taskLocalID\":\"\(payload.taskLocalID.uuidString)\",\"text\":\"Mine\"}"
            try item.update(db)
        }
        fixture.network.comments[0].comment = "Theirs"
        try await fixture.drain()

        #expect(fixture.network.updatedComments.map(\.text) == ["Mine"])
    }

    @Test
    func `editing again during an upload starts from the uploaded text`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.edit("First")
        let sent = try await fixture.store.read { db in try #require(MutationQueueRecord.fetchAll(db).first) }
        try await fixture.edit("Second")
        fixture.network.comments[0].comment = "First"
        try await fixture.store.write { db in
            try SyncEngine.completePush(sent, updatedAt: nil, commentText: "First", db: db)
        }
        try await fixture.drain()

        #expect(fixture.network.comments.map(\.comment) == ["Second"])
        #expect(try await fixture.pending().isEmpty)
    }

    @Test
    func `a failed check leaves the edit queued without sending it`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try await fixture.edit("Mine")
        fixture.network.fetchError = .offline
        await #expect(throws: VikunjaError.offline) { try await fixture.drain() }
        #expect(try await fixture.pending().map(\.status) == [.pending])

        fixture.network.fetchError = .network("timeout")
        try await fixture.drain()
        #expect(try await fixture.pending().map(\.status) == [.failed])
        #expect(fixture.network.updatedComments.isEmpty)
        #expect(try await fixture.shown() == ["Mine"])
    }

    @Test
    func `a conflicted comment moves to task recovery when its task is deleted`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, _) = try await fixture.conflict(server: "Theirs")
        fixture.tasks.tasks = []

        await #expect(throws: TaskConflictTargetUnavailable.self) {
            _ = try await fixture.resolver.refreshConflict(operationID: id)
        }
        #expect(try await fixture.pending().map(\.unavailableTaskChanges) == [[.comment("Mine")]])
    }

    @Test
    func `task detail observes only its own open conflicts`() async throws {
        let fixture = try await Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (id, conflict) = try await fixture.conflict(server: "Theirs")

        var own = await fixture.resolver.observeConflicts(taskID: 10).makeAsyncIterator()
        #expect(try await own.next() == [TaskCommentConflictReference(operationID: id, conflict: conflict)])
        var other = await fixture.resolver.observeConflicts(taskID: 11).makeAsyncIterator()
        #expect(try await other.next()?.isEmpty == true)
        _ = try await fixture.resolver.resolveConflict(operationID: id, seen: conflict, keeping: .server)
        #expect(try await own.next()?.isEmpty == true)
    }
}

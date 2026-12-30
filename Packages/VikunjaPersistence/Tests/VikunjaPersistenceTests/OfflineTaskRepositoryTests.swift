import Foundation
import Testing
import VikunjaCore
@testable import VikunjaPersistence

private actor FakeReachabilityMonitor: ReachabilityMonitoring {
    var isReachable: Bool

    init(isReachable: Bool) {
        self.isReachable = isReachable
    }

    func reachabilityRegained() async -> AsyncStream<Void> {
        AsyncStream { _ in }
    }

    func setReachable(_ value: Bool) {
        isReachable = value
    }
}

private struct CancellingSyncRequester: SyncRequesting {
    func requestSync() async {
        withUnsafeCurrentTask { $0?.cancel() }
    }
}

struct OfflineTaskRepositoryTests {
    private struct Fixture {
        let repository: OfflineTaskRepository
        let store: LocalStore
        let network: FakeTaskRepository
        let accountID: UUID
        let syncRequester: TestSyncRequester
        let reachability: FakeReachabilityMonitor
        /// A project already present locally (as if `pullProjects()` had
        /// already synced it), so `create`/`update`/`fetchTasks` have a real
        /// project to resolve `projectLocalID` against.
        let project: EntityID
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    @discardableResult
    private func seedProject(
        in store: LocalStore,
        accountID: UUID,
        remoteID: Int? = 1,
    ) async throws -> ProjectRecord {
        let row = ProjectRecord(
            localID: UUID(), accountID: accountID, remoteID: remoteID, title: "Groceries", description: nil,
            isArchived: false, isFavorite: false, parentProjectLocalID: nil, position: 0, hexColor: "",
            serverUpdatedAt: nil,
        )
        try await store.write { db in try row.insert(db) }
        return row
    }

    private func makeRepository(
        online: Bool,
        accountID: UUID = UUID(),
        network: FakeTaskRepository = FakeTaskRepository(),
        directory: URL? = nil,
    ) async throws -> Fixture {
        let store = try LocalStore(directory: directory ?? temporaryDirectory())
        let project = try await seedProject(in: store, accountID: accountID)
        let engine = SyncEngine(
            localStore: store, projectRepository: FakeProjectRepository(),
            labelRepository: FakeLabelRepository(), taskRepository: network,
            relationRepository: FakeTaskRelationRepository(), accountID: accountID,
        )
        let reachability = FakeReachabilityMonitor(isReachable: online)
        let syncRequester = TestSyncRequester(engine: engine, reachability: reachability)
        let repository = OfflineTaskRepository(
            localStore: store, accountID: accountID,
            syncRequester: syncRequester,
        )
        return Fixture(
            repository: repository, store: store, network: network, accountID: accountID,
            syncRequester: syncRequester, reachability: reachability,
            project: project.remoteID.map(EntityID.remote) ?? .local(project.localID),
        )
    }

    @Test
    func `fetchTasks is empty for a freshly created local store`() async throws {
        let fixture = try await makeRepository(online: false)
        #expect(try await fixture.repository.fetchTasks(projectID: 1).isEmpty)
    }

    @Test
    func `fetchTasks returns nothing for a project this account has never heard of`() async throws {
        let fixture = try await makeRepository(online: false)
        #expect(try await fixture.repository.fetchTasks(projectID: 999).isEmpty)
    }

    @Test
    func `fetchTasks reads virtual membership while keeping the real project on the task`() async throws {
        let fixture = try await makeRepository(online: false)
        let favorites = ProjectRecord(
            localID: UUID(), accountID: fixture.accountID, remoteID: -1, title: "Favorites", description: nil,
            isArchived: false, isFavorite: false, parentProjectLocalID: nil, position: 0, hexColor: "",
            serverUpdatedAt: nil,
        )
        // Resolve the real project's local id rather than ever assigning the
        // Favorites id to TaskRecord.projectLocalID.
        let realProject = try await fixture.store.read { db in
            try #require(ProjectRecord.fetchAll(db).first { $0.remoteID == 1 })
        }
        let realTask = TaskRecord(
            localID: UUID(), accountID: fixture.accountID, remoteID: 10, title: "Buy milk", description: nil,
            isDone: false, dueDate: nil, priority: 0, projectLocalID: realProject.localID, serverUpdatedAt: nil,
        )
        try await fixture.store.write { db in
            try favorites.insert(db)
            try realTask.insert(db)
            try VirtualProjectTaskRecord(
                accountID: fixture.accountID,
                projectLocalID: favorites.localID,
                taskLocalID: realTask.localID,
                position: 0,
            ).insert(db)
        }

        let fetched = try await fixture.repository.fetchTasks(projectID: -1)

        #expect(fetched.map(\.title) == ["Buy milk"])
        #expect(fetched.first?.projectID == 1)

        _ = try await fixture.store.write { db in try realTask.delete(db) }
        let afterTaskDeletion = try await fixture.store.read { db in
            try VirtualProjectTaskRecord.fetchAll(db)
        }
        #expect(afterTaskDeletion.isEmpty)

        try await fixture.store.write { db in
            try realTask.insert(db)
            try VirtualProjectTaskRecord(
                accountID: fixture.accountID,
                projectLocalID: favorites.localID,
                taskLocalID: realTask.localID,
                position: 0,
            ).insert(db)
            try favorites.delete(db)
        }
        let afterProjectDeletion = try await fixture.store.read { db in
            try VirtualProjectTaskRecord.fetchAll(db)
        }
        #expect(afterProjectDeletion.isEmpty)
    }

    @Test
    func `create on a cold never-synced account is not undone by its own cold-start pull`() async throws {
        // Regression test: mirrors `OfflineProjectRepositoryTests`'s own -
        // `create` must read back the row it just wrote without routing
        // through the public `fetchTask(id:)`'s cold-pull trigger, or a
        // never-synced account's first task would get wiped by a pull that
        // doesn't echo back what `create` just pushed.
        let fixture = try await makeRepository(online: true)

        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project),
        )

        #expect(created.title == "Buy milk")
        #expect(created.id.remoteValue != nil)
        let tasks = try await fixture.repository.fetchTasks(projectID: 1)
        #expect(tasks.map(\.title) == ["Buy milk"])
    }

    @Test
    func `create reports the durable task when interrupted after commit`() async throws {
        let fixture = try await makeRepository(online: false)
        let repository = OfflineTaskRepository(
            localStore: fixture.store, accountID: fixture.accountID, syncRequester: CancellingSyncRequester(),
        )

        let created = try await Task {
            try await repository.create(VikunjaTask(id: 0, title: "Buy milk", projectID: fixture.project))
        }.value

        #expect(try await fixture.repository.fetchTasks(projectID: fixture.project) == [created])
        let queued = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(queued.map(\.operation) == [.create])
    }

    @Test
    func `create while offline returns a local id and leaves the mutation queued`() async throws {
        let fixture = try await makeRepository(online: false)

        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project),
        )

        guard case .local = created.id else {
            Issue.record("expected a local id while offline, got \(created.id)")
            return
        }
        #expect(created.title == "Buy milk")
        #expect(fixture.network.createdTasks.isEmpty)
        let queued = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(queued.count == 1)
        #expect(queued[0].operation == .create)
        #expect(queued[0].status == .pending)
    }

    @Test func `quick add due instant survives offline creation failed sync and reconnection`() async throws {
        let fixture = try await makeRepository(online: false)
        let formatter = ISO8601DateFormatter()
        let reference = try #require(formatter.date(from: "2026-11-05T12:00:00Z"))
        let expected = try #require(formatter.date(from: "2026-11-06T23:59:59Z"))
        let zone = try #require(TimeZone(identifier: "UTC"))
        let parsed = QuickAddParser.parse(
            "Buy milk mañana", projects: [], syntax: .todoist,
            dateContext: .init(referenceDate: reference, timeZone: zone, languages: [.spanish, .english]),
        )
        #expect(parsed.dueDate == expected)
        let created = try await fixture.repository.create(
            VikunjaTask(id: 0, title: parsed.title, dueDate: parsed.dueDate, projectID: fixture.project),
        )
        #expect(created.title == "Buy milk")
        #expect(created.dueDate == expected)
        #expect(try await fixture.repository.fetchTask(id: created.id).dueDate == expected)
        let pending = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(pending.count == 1)
        await fixture.syncRequester.requestSync()
        #expect(fixture.network.createdTasks.isEmpty)

        fixture.network.createError = VikunjaError.network("unavailable")
        await fixture.reachability.setReachable(true)
        await fixture.syncRequester.requestSync()
        let failed = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(failed.first?.status == .failed)
        #expect(failed.first?.retryCount == 1)
        #expect(failed.first?.payload == pending.first?.payload)
        #expect(try await fixture.repository.fetchTask(id: created.id).dueDate == expected)

        fixture.network.createError = nil
        await fixture.syncRequester.requestSync()
        let sent = try #require(fixture.network.createdTasks.first)
        #expect(sent.title == "Buy milk")
        #expect(sent.dueDate == expected)
        #expect(fixture.network.createdTasks.count == 1)
        let remaining = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(remaining.isEmpty)
        #expect(try await fixture.repository.fetchTask(id: created.id).dueDate == expected)
    }

    @Test
    func `create while online drains immediately and returns the servers remote id`() async throws {
        let fixture = try await makeRepository(online: true)

        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project),
        )

        #expect(created.id.remoteValue != nil)
        #expect(fixture.network.createdTasks.map(\.title) == ["Buy milk"])
        let queued = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(queued.isEmpty)
    }

    @Test
    func `create under a project that does not exist locally fails rather than inserting a dangling row`() async throws {
        let fixture = try await makeRepository(online: false)
        await #expect(throws: VikunjaError.self) {
            try await fixture.repository.create(
                VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: .remote(999)),
            )
        }
    }

    @Test
    func `fetchTasks reflects a task created offline`() async throws {
        let fixture = try await makeRepository(online: false)
        _ = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project),
        )

        let tasks = try await fixture.repository.fetchTasks(projectID: 1)

        #expect(tasks.map(\.title) == ["Buy milk"])
    }

    @Test
    func `create persists reminders locally`() async throws {
        let fixture = try await makeRepository(online: false)
        let reminder = TaskReminder(reminder: Date(timeIntervalSince1970: 2_000_000_000))

        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project, reminders: [reminder]),
        )

        #expect(created.reminders == [reminder])
        let fetched = try await fixture.repository.fetchTask(id: created.id)
        #expect(fetched.reminders == [reminder])
    }

    @Test
    func `update replaces a tasks reminders`() async throws {
        let fixture = try await makeRepository(online: false)
        let first = TaskReminder(reminder: Date(timeIntervalSince1970: 2_000_000_000))
        let second = TaskReminder(
            reminder: Date(timeIntervalSince1970: 2_000_100_000), relativePeriod: -3600, relativeTo: .dueDate,
        )
        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project, reminders: [first]),
        )

        let updated = try await fixture.repository.update(
            VikunjaTask(
                id: created.id, title: "Buy milk", projectID: fixture.project, reminders: [second],
            ),
        )

        #expect(updated.reminders == [second])
        let fetched = try await fixture.repository.fetchTask(id: created.id)
        #expect(fetched.reminders == [second])
    }

    @Test
    func `update clears a tasks reminders when the new state has none`() async throws {
        let fixture = try await makeRepository(online: false)
        let reminder = TaskReminder(reminder: Date(timeIntervalSince1970: 2_000_000_000))
        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project, reminders: [reminder]),
        )

        let updated = try await fixture.repository.update(
            VikunjaTask(id: created.id, title: "Buy milk", projectID: fixture.project),
        )

        #expect(updated.reminders.isEmpty)
        let fetched = try await fixture.repository.fetchTask(id: created.id)
        #expect(fetched.reminders.isEmpty)
    }

    @Test
    func `online create pushes reminders to the network and keeps the echoed set`() async throws {
        let fixture = try await makeRepository(online: true)
        let reminder = TaskReminder(reminder: Date(timeIntervalSince1970: 2_000_000_000))

        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project, reminders: [reminder]),
        )

        #expect(fixture.network.createdTasks.first?.reminders == [reminder])
        #expect(created.reminders == [reminder])
    }

    @Test
    func `fetchTask throws notFound for an id that was never created`() async throws {
        let fixture = try await makeRepository(online: false)
        await #expect(throws: VikunjaError.self) {
            try await fixture.repository.fetchTask(id: .remote(999))
        }
    }

    @Test
    func `updating a task that never synced coalesces into its still pending create`() async throws {
        let fixture = try await makeRepository(online: false)
        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project),
        )

        let updated = try await fixture.repository.update(
            VikunjaTask(id: created.id, title: "Buy milk and eggs", projectID: fixture.project),
        )

        #expect(updated.title == "Buy milk and eggs")
        guard case .local = updated.id else {
            Issue.record("expected the id to still be local, got \(updated.id)")
            return
        }
        let queued = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(queued.count == 1)
        #expect(queued[0].operation == .create)
        #expect(fixture.network.createdTasks.isEmpty)
    }

    @Test
    func `editing a synced task twice while offline coalesces into one queued update`() async throws {
        let accountID = UUID()
        let network = FakeTaskRepository()
        let store = try LocalStore(directory: temporaryDirectory())
        let project = try await seedProject(in: store, accountID: accountID)
        let projectID: EntityID = project.remoteID.map(EntityID.remote) ?? .local(project.localID)
        let onlineRepository = OfflineTaskRepository(
            localStore: store, accountID: accountID,
            syncRequester: TestSyncRequester(engine: SyncEngine(
                localStore: store, projectRepository: FakeProjectRepository(),
                labelRepository: FakeLabelRepository(), taskRepository: network,
                relationRepository: FakeTaskRelationRepository(), accountID: accountID,
            ), reachability: FakeReachabilityMonitor(isReachable: true)),
        )
        let created = try await onlineRepository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: projectID),
        )
        #expect(created.id.remoteValue != nil)

        let offlineRepository = OfflineTaskRepository(
            localStore: store, accountID: accountID,
            syncRequester: TestSyncRequester(engine: SyncEngine(
                localStore: store, projectRepository: FakeProjectRepository(),
                labelRepository: FakeLabelRepository(), taskRepository: network,
                relationRepository: FakeTaskRelationRepository(), accountID: accountID,
            ), reachability: FakeReachabilityMonitor(isReachable: false)),
        )
        _ = try await offlineRepository.update(VikunjaTask(id: created.id, title: "Buy milk v2", projectID: projectID))
        let updated = try await offlineRepository.update(
            VikunjaTask(id: created.id, title: "Buy milk v3", projectID: projectID),
        )

        #expect(updated.title == "Buy milk v3")
        let queued = try await store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(queued.count == 1)
        #expect(queued[0].operation == .update)
    }

    @Test
    func `deleting a task that never synced removes it and its pending create`() async throws {
        let fixture = try await makeRepository(online: false)
        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project),
        )

        try await fixture.repository.delete(id: created.id)

        #expect(try await fixture.repository.fetchTasks(projectID: 1).isEmpty)
        let rows = try await fixture.store.read { db in try TaskRecord.fetchAll(db) }
        #expect(rows.isEmpty)
        let queued = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(queued.isEmpty)
    }

    @Test
    func `deleting a synced task while offline hides it immediately but keeps it queued`() async throws {
        let accountID = UUID()
        let network = FakeTaskRepository()
        let store = try LocalStore(directory: temporaryDirectory())
        let project = try await seedProject(in: store, accountID: accountID)
        let projectID: EntityID = project.remoteID.map(EntityID.remote) ?? .local(project.localID)
        let onlineRepository = OfflineTaskRepository(
            localStore: store, accountID: accountID,
            syncRequester: TestSyncRequester(engine: SyncEngine(
                localStore: store, projectRepository: FakeProjectRepository(),
                labelRepository: FakeLabelRepository(), taskRepository: network,
                relationRepository: FakeTaskRelationRepository(), accountID: accountID,
            ), reachability: FakeReachabilityMonitor(isReachable: true)),
        )
        let created = try await onlineRepository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: projectID),
        )

        let offlineRepository = OfflineTaskRepository(
            localStore: store, accountID: accountID,
            syncRequester: TestSyncRequester(engine: SyncEngine(
                localStore: store, projectRepository: FakeProjectRepository(),
                labelRepository: FakeLabelRepository(), taskRepository: network,
                relationRepository: FakeTaskRelationRepository(), accountID: accountID,
            ), reachability: FakeReachabilityMonitor(isReachable: false)),
        )
        try await offlineRepository.delete(id: created.id)

        #expect(try await offlineRepository.fetchTasks(projectID: 1).isEmpty)
        let rows = try await store.read { db in try TaskRecord.fetchAll(db) }
        #expect(rows.count == 1) // still present until the drain actually confirms the delete
        let queued = try await store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(queued.count == 1)
        #expect(queued[0].operation == .delete)
    }

    @Test func `multiple offline deletions survive sync rejection and retry after reconnection`() async throws {
        let fixture = try await makeRepository(online: true)
        let first = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "First", projectID: fixture.project),
        )
        let second = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Second", projectID: fixture.project),
        )
        await fixture.reachability.setReachable(false)
        let local = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Never synced", projectID: fixture.project),
        )
        for task in [first, second, local] {
            try await fixture.repository.delete(id: task.id)
        }
        #expect(try await fixture.repository.fetchTasks(projectID: fixture.project).isEmpty)
        let pending = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(pending.count == 2)
        #expect(pending.allSatisfy { $0.operation == .delete && $0.status == .pending })
        #expect(fixture.network.deletedIDs.isEmpty)

        fixture.network.deleteError = VikunjaError.network("Server unavailable")
        await fixture.reachability.setReachable(true)
        await fixture.syncRequester.requestSync()
        let failed = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(failed.count == 2)
        #expect(failed.allSatisfy { $0.operation == .delete && $0.lastError != nil })
        #expect(try await fixture.repository.fetchTasks(projectID: fixture.project).isEmpty)

        fixture.network.deleteError = nil
        await fixture.syncRequester.requestSync()
        #expect(try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }.isEmpty)
        #expect(Set(fixture.network.deletedIDs) == Set([first.id, second.id].compactMap(\.remoteValue)))
        #expect(try await fixture.repository.fetchTasks(projectID: fixture.project).isEmpty)
    }

    @Test
    func `deleting a synced task while online drains and truly removes the row`() async throws {
        let fixture = try await makeRepository(online: true)
        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project),
        )

        try await fixture.repository.delete(id: created.id)

        let rows = try await fixture.store.read { db in try TaskRecord.fetchAll(db) }
        #expect(rows.isEmpty)
        let queued = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(queued.isEmpty)
    }

    @Test
    func `searchTasks matches by title across every project`() async throws {
        let fixture = try await makeRepository(online: false)
        _ = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project),
        )
        _ = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Write report", projectID: fixture.project),
        )

        let results = try await fixture.repository.searchTasks(query: "milk")

        #expect(results.map(\.title) == ["Buy milk"])
    }

    @Test func `structured search uses pending label additions removals and OR without network reads`() async throws {
        let fixture = try await makeRepository(online: false)
        let labels = OfflineLabelRepository(
            localStore: fixture.store, accountID: fixture.accountID, syncRequester: fixture.syncRequester,
        )
        let bug = try await labels.create(Label(id: .local(UUID()), title: "Bug", hexColor: ""))
        let urgent = try await labels.create(Label(id: .local(UUID()), title: "Urgent", hexColor: ""))
        let first = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Login bug", priority: .high, projectID: fixture.project),
        )
        let second = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Login urgent", priority: .high, projectID: fixture.project),
        )
        try await labels.addLabel(bug.id, toTask: first.id)
        try await labels.addLabel(urgent.id, toTask: first.id)
        try await labels.addLabel(urgent.id, toTask: second.id)
        let query = QuickAddParser.searchQuery("*Bug *Urgent +groceries !3 login", syntax: .vikunja)
        #expect(try await Set(fixture.repository.searchTasks(matching: query).map(\.id)) == [first.id, second.id])
        try await labels.removeLabel(bug.id, fromTask: first.id)
        let bugQuery = QuickAddParser.searchQuery("*Bug login", syntax: .vikunja)
        #expect(try await fixture.repository.searchTasks(matching: bugQuery).isEmpty)
        #expect(try await fixture.repository.searchTasks(matching: query).count == 2)
        try await fixture.repository.delete(id: second.id)
        #expect(try await fixture.repository.searchTasks(matching: query).map(\.id) == [first.id])
        #expect(fixture.network.fetchTasksCallCount == 0)
        #expect(fixture.network.createdTasks.isEmpty)
    }

    @Test func `structured search preserves matches through failed sync and identity changes`() async throws {
        let fixture = try await makeRepository(online: false)
        let labelNetwork = FakeLabelRepository()
        let labels = OfflineLabelRepository(
            localStore: fixture.store, accountID: fixture.accountID, syncRequester: fixture.syncRequester,
        )
        let label = try await labels.create(Label(id: .local(UUID()), title: "Bug", hexColor: ""))
        let task = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Login", projectID: fixture.project),
        )
        try await labels.addLabel(label.id, toTask: task.id)
        let query = QuickAddParser.searchQuery("*Bug login", syntax: .vikunja)
        #expect(try await fixture.repository.searchTasks(matching: query).map(\.id) == [task.id])
        let engine = SyncEngine(
            localStore: fixture.store, projectRepository: FakeProjectRepository(),
            labelRepository: labelNetwork, taskRepository: fixture.network,
            relationRepository: FakeTaskRelationRepository(), accountID: fixture.accountID,
        )
        labelNetwork.addLabelError = VikunjaError.network("unavailable")
        try await engine.drainLabelMutations()
        try await engine.drainTaskMutations()
        let failed = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(failed.contains { $0.operation == .addLabel && $0.status == .failed })
        let afterFailure = try await fixture.repository.searchTasks(matching: query)
        #expect(afterFailure.count == 1)
        #expect(afterFailure.first?.id.remoteValue != nil)
        #expect(afterFailure.first?.labels.first?.id.remoteValue != nil)
        labelNetwork.addLabelError = nil
        try await engine.drainTaskMutations()
        #expect(try await fixture.repository.searchTasks(matching: query).map(\.id) == afterFailure.map(\.id))
        let remaining = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(remaining.isEmpty)
    }

    @Test func `unknown structured names stay read only and never expose another account`() async throws {
        let fixture = try await makeRepository(online: false)
        let own = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Login", projectID: fixture.project),
        )
        let otherAccount = UUID()
        let otherProject = try await seedProject(in: fixture.store, accountID: otherAccount, remoteID: 2)
        let other = OfflineTaskRepository(
            localStore: fixture.store, accountID: otherAccount, syncRequester: NoopKanbanSyncRequester(),
        )
        _ = try await other.create(
            VikunjaTask(id: .local(UUID()), title: "Login", projectID: .local(otherProject.localID)),
        )
        let otherLabel = LabelRecord(
            localID: UUID(), accountID: otherAccount, remoteID: 99, title: "Bug", hexColor: "",
        )
        try await fixture.store.write { db in try otherLabel.insert(db) }
        let before = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        for input in ["*Bug", "*Bgu +Missing login"] {
            let query = QuickAddParser.searchQuery(input, syntax: .vikunja)
            #expect(try await fixture.repository.searchTasks(matching: query).map(\.id) == [own.id])
        }
        let after = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(after == before)
    }

    @Test func `structured search follows cached conflict state without changing pending resolution`() async throws {
        let fixture = try await makeRepository(online: true)
        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Original", projectID: fixture.project),
        )
        await fixture.reachability.setReachable(false)
        var local = try await fixture.repository.fetchTask(id: created.id)
        local.title = "Login local"
        local.priority = .high
        _ = try await fixture.repository.update(local)
        let localQuery = QuickAddParser.searchQuery("!3 login", syntax: .vikunja)
        #expect(try await fixture.repository.searchTasks(matching: localQuery).map(\.title) == ["Login local"])
        fixture.network.tasks[0].title = "External edit"
        fixture.network.tasks[0].updated = Date().addingTimeInterval(60)
        await fixture.reachability.setReachable(true)
        await fixture.syncRequester.requestSync()
        let queue = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(queue.contains { $0.needsConflictResolution })
        // The existing conflict flow pulls the server version into the cache,
        // retaining the local desired fields in the queued edit for recovery.
        #expect(try await fixture.repository.searchTasks(matching: localQuery).isEmpty)
        let query = QuickAddParser.searchQuery("external", syntax: .vikunja)
        let found = try await fixture.repository.searchTasks(matching: query)
        #expect(found.map(\.title) == ["External edit"])
        let afterSearch = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(afterSearch == queue)
    }

    @Test
    func `fetchTasks never returns another accounts rows`() async throws {
        let store = try LocalStore(directory: temporaryDirectory())
        let accountA = UUID()
        let accountB = UUID()
        let projectA = try await seedProject(in: store, accountID: accountA)
        let projectB = try await seedProject(in: store, accountID: accountB)
        let networkA = FakeTaskRepository()
        let networkB = FakeTaskRepository()
        let repositoryA = OfflineTaskRepository(
            localStore: store, accountID: accountA,
            syncRequester: TestSyncRequester(engine: SyncEngine(
                localStore: store, projectRepository: FakeProjectRepository(),
                labelRepository: FakeLabelRepository(), taskRepository: networkA,
                relationRepository: FakeTaskRelationRepository(), accountID: accountA,
            ), reachability: FakeReachabilityMonitor(isReachable: false)),
        )
        let repositoryB = OfflineTaskRepository(
            localStore: store, accountID: accountB,
            syncRequester: TestSyncRequester(engine: SyncEngine(
                localStore: store, projectRepository: FakeProjectRepository(),
                labelRepository: FakeLabelRepository(), taskRepository: networkB,
                relationRepository: FakeTaskRelationRepository(), accountID: accountB,
            ), reachability: FakeReachabilityMonitor(isReachable: false)),
        )
        _ = try await repositoryA.create(
            VikunjaTask(id: .local(UUID()), title: "Account A's task", projectID: .local(projectA.localID)),
        )
        _ = try await repositoryB.create(
            VikunjaTask(id: .local(UUID()), title: "Account B's task", projectID: .local(projectB.localID)),
        )

        let tasksA = try await repositoryA.fetchTasks(projectID: 1)
        let tasksB = try await repositoryB.fetchTasks(projectID: 1)

        #expect(tasksA.map(\.title) == ["Account A's task"])
        #expect(tasksB.map(\.title) == ["Account B's task"])
    }

    @Test
    func `fetchTasks resolves a tasks cached label ids against the local label table`() async throws {
        // Regression test: `TaskRecord` has no storage for a task's own
        // fields' worth of label details, only the ids `pullTasks` cached
        // (`TaskRecord.labelRemoteIDs`) - resolving them back to real
        // `Label` values (title, color) by joining against the local
        // `label` table (already synced by `OfflineLabelRepository`) is
        // what makes a synced task's labels show up at all.
        let fixture = try await makeRepository(online: false)
        let labelRow = LabelRecord(
            localID: UUID(), accountID: fixture.accountID, remoteID: 5, title: "Urgent", hexColor: "ff0000",
        )
        try await fixture.store.write { db in try labelRow.insert(db) }
        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project),
        )
        guard case let .local(localID) = created.id else {
            Issue.record("expected a local id while offline, got \(created.id)")
            return
        }
        // Simulates what `pullTasks` would have cached after a real pull -
        // this repository's own `create`/`update` never touch
        // `labelRemoteIDs` themselves; it's `SyncEngine.drainTaskLabelMutation`
        // that patches it, once an `addLabel`/`removeLabel` actually drains.
        try await fixture.store.write { db in
            guard var row = try TaskRecord.fetchOne(db, key: localID) else { return }
            row.labelRemoteIDs = "5"
            try row.save(db)
        }

        let tasks = try await fixture.repository.fetchTasks(projectID: 1)

        #expect(tasks.first?.labels == [Label(id: .remote(5), title: "Urgent", hexColor: "ff0000")])
    }

    private func queueTaskLabelMutation(
        operation: MutationOperation,
        taskLocalID: UUID,
        labelLocalID: UUID,
        accountID: UUID,
        in store: LocalStore,
    ) async throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let payload = try String(
            data: encoder.encode(TaskLabelMutationPayload(labelLocalID: labelLocalID)), encoding: .utf8,
        )
        try await store.write { db in
            var item = MutationQueueRecord(
                id: nil, accountID: accountID, entityType: .task, operation: operation, targetLocalID: taskLocalID,
                payload: payload, createdAt: Date(), retryCount: 0, lastError: nil, status: .pending,
                needsConflictResolution: false,
            )
            try item.insert(db)
        }
    }

    @Test
    func `fetchTasks shows a label still only queued, before the attach has synced`() async throws {
        // Regression test: a label attached to a task that's still entirely
        // local (neither the task nor the label has a remote id yet, or the
        // device is simply offline) used to be invisible everywhere, since
        // `TaskRecord.labelRemoteIDs` only gets patched once
        // `drainTaskLabelMutation` actually succeeds - a queued-but-not-yet-
        // drained `addLabel` must still show up immediately.
        let fixture = try await makeRepository(online: false)
        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project),
        )
        guard case let .local(taskLocalID) = created.id else {
            Issue.record("expected a local id while offline, got \(created.id)")
            return
        }
        let labelRow = LabelRecord(
            localID: UUID(), accountID: fixture.accountID, remoteID: nil, title: "Urgent", hexColor: "ff0000",
        )
        try await fixture.store.write { db in try labelRow.insert(db) }
        try await queueTaskLabelMutation(
            operation: .addLabel, taskLocalID: taskLocalID, labelLocalID: labelRow.localID,
            accountID: fixture.accountID, in: fixture.store,
        )

        let tasks = try await fixture.repository.fetchTasks(projectID: 1)

        #expect(tasks.first?.labels == [Label(id: .local(labelRow.localID), title: "Urgent", hexColor: "ff0000")])
    }

    @Test
    func `fetchTask hides a cached label once its removal is queued, before the drain confirms it`() async throws {
        let fixture = try await makeRepository(online: false)
        let labelRow = LabelRecord(
            localID: UUID(), accountID: fixture.accountID, remoteID: 5, title: "Urgent", hexColor: "ff0000",
        )
        try await fixture.store.write { db in try labelRow.insert(db) }
        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Buy milk", projectID: fixture.project),
        )
        guard case let .local(taskLocalID) = created.id else {
            Issue.record("expected a local id while offline, got \(created.id)")
            return
        }
        try await fixture.store.write { db in
            guard var row = try TaskRecord.fetchOne(db, key: taskLocalID) else { return }
            row.labelRemoteIDs = "5"
            try row.save(db)
        }
        try await queueTaskLabelMutation(
            operation: .removeLabel, taskLocalID: taskLocalID, labelLocalID: labelRow.localID,
            accountID: fixture.accountID, in: fixture.store,
        )

        let task = try await fixture.repository.fetchTask(id: created.id)

        #expect(task.labels.isEmpty)
    }

    @Test(arguments: [RelationKind.subtask, .blocked, .blocking, .related], [false, true])
    func `related task completion survives reload while its update is pending`(
        kind: RelationKind, initiallyDone: Bool,
    ) async throws {
        let fixture = try await makeRepository(online: false)
        let projectLocalID = try await fixture.store.read { db in
            try #require(try ProjectRecord.fetchAll(db).first).localID
        }
        let owner = TaskRecord(
            localID: UUID(), accountID: fixture.accountID, remoteID: 10, title: "Report", description: nil,
            isDone: false, dueDate: nil, priority: 0, projectLocalID: projectLocalID, serverUpdatedAt: nil,
        )
        let other = TaskRecord(
            localID: UUID(), accountID: fixture.accountID, remoteID: 11, title: "Outline", description: nil,
            isDone: initiallyDone, dueDate: nil, priority: 0, projectLocalID: projectLocalID, serverUpdatedAt: nil,
        )
        let relation = TaskRelationRecord(
            localID: UUID(), accountID: fixture.accountID, taskLocalID: owner.localID, kind: kind,
            otherTaskRemoteID: 11, otherProjectRemoteID: 1, title: "Outline", isDone: initiallyDone,
        )
        try await fixture.store.write { db in
            try owner.insert(db)
            try other.insert(db)
            try relation.insert(db)
        }
        var updated = try await fixture.repository.fetchTask(id: 11)
        updated.isDone.toggle()
        _ = try await fixture.repository.update(updated)

        let reloaded = try await fixture.repository.fetchTask(id: 10)
        let listed = try await fixture.repository.fetchTasks(projectID: fixture.project)
        let searched = try await fixture.repository.searchTasks(query: "Report")
        for task in try [reloaded, #require(listed.first { $0.id == 10 }), #require(searched.first)] {
            let relations = task.subtasks + task.dependsOn + task.blocks + (task.otherRelations[kind] ?? [])
            #expect(relations == [TaskRelation(id: 11, title: "Outline", isDone: !initiallyDone, projectID: 1)])
        }
        let pending = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(pending.contains { $0.targetLocalID == other.localID && $0.status == .pending })
    }

    private func queueTaskRelationMutation(
        operation: MutationOperation,
        taskLocalID: UUID,
        kind: RelationKind,
        otherTaskLocalID: UUID,
        in fixture: Fixture,
    ) async throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let payload = try String(
            data: encoder.encode(TaskRelationMutationPayload(kind: kind, otherTaskLocalID: otherTaskLocalID)),
            encoding: .utf8,
        )
        try await fixture.store.write { db in
            var item = MutationQueueRecord(
                id: nil, accountID: fixture.accountID, entityType: .task, operation: operation,
                targetLocalID: taskLocalID, payload: payload, createdAt: Date(), retryCount: 0, lastError: nil,
                status: .pending, needsConflictResolution: false,
            )
            try item.insert(db)
        }
    }

    @Test
    func `fetchTasks shows a relation still only queued, before the attach has synced`() async throws {
        // Regression test: a relation between two tasks that are still
        // entirely local (neither has a remote id yet) used to be invisible
        // everywhere, since the `taskRelation` cache table only gets
        // patched once `drainTaskRelationMutation` actually succeeds - a
        // queued-but-not-yet-drained `addRelation` must still show up
        // immediately.
        let fixture = try await makeRepository(online: false)
        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Write report", projectID: fixture.project),
        )
        guard case let .local(taskLocalID) = created.id else {
            Issue.record("expected a local id while offline, got \(created.id)")
            return
        }
        let otherTask = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Outline", projectID: fixture.project),
        )
        guard case let .local(otherTaskLocalID) = otherTask.id else {
            Issue.record("expected a local id while offline, got \(otherTask.id)")
            return
        }
        try await queueTaskRelationMutation(
            operation: .addRelation, taskLocalID: taskLocalID, kind: .subtask, otherTaskLocalID: otherTaskLocalID,
            in: fixture,
        )

        let task = try await fixture.repository.fetchTask(id: created.id)

        #expect(task.subtasks == [TaskRelation(id: otherTask.id, title: "Outline", projectID: fixture.project)])
    }

    @Test
    func `fetchTask shows the inverse side of a relation queued from the other task, before either has synced`(
    ) async throws {
        // Regression test: `addRelation` is queued from the owner task's
        // perspective only (`TaskRelationMutationPayload.otherTaskLocalID`
        // identifies the other side), so the other task's own screen used
        // to show nothing until a drain actually ran - even though both
        // sides of the relation are already fully known locally. Opening
        // the *other* task's screen while both are still local-only must
        // show the inverse relation (here, `parenttask`, the mirror of
        // `subtask`) immediately too.
        let fixture = try await makeRepository(online: false)
        let owner = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Write report", projectID: fixture.project),
        )
        guard case let .local(ownerLocalID) = owner.id else {
            Issue.record("expected a local id while offline, got \(owner.id)")
            return
        }
        let otherTask = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Outline", projectID: fixture.project),
        )
        guard case let .local(otherTaskLocalID) = otherTask.id else {
            Issue.record("expected a local id while offline, got \(otherTask.id)")
            return
        }
        try await queueTaskRelationMutation(
            operation: .addRelation, taskLocalID: ownerLocalID, kind: .subtask,
            otherTaskLocalID: otherTaskLocalID, in: fixture,
        )

        let task = try await fixture.repository.fetchTask(id: otherTask.id)

        let expected = TaskRelation(id: owner.id, title: "Write report", projectID: fixture.project)
        #expect(task.otherRelations[.parenttask] == [expected])
    }

    @Test
    func `fetchTask hides a cached relation once its removal is queued, before the drain confirms it`() async throws {
        let fixture = try await makeRepository(online: false)
        let created = try await fixture.repository.create(
            VikunjaTask(id: .local(UUID()), title: "Write report", projectID: fixture.project),
        )
        guard case let .local(taskLocalID) = created.id else {
            Issue.record("expected a local id while offline, got \(created.id)")
            return
        }
        let projectLocalID = try await fixture.store.read { db in
            try #require(try ProjectRecord.fetchAll(db).first { $0.accountID == fixture.accountID }).localID
        }
        let otherTaskRow = TaskRecord(
            localID: UUID(), accountID: fixture.accountID, remoteID: 6, title: "Outline", description: nil,
            isDone: false, dueDate: nil, priority: 0, projectLocalID: projectLocalID, serverUpdatedAt: nil,
        )
        let relationRow = TaskRelationRecord(
            localID: UUID(), accountID: fixture.accountID, taskLocalID: taskLocalID, kind: .subtask,
            otherTaskRemoteID: 6, otherProjectRemoteID: 1, title: "Outline", isDone: false,
        )
        try await fixture.store.write { db in
            try otherTaskRow.insert(db)
            try relationRow.insert(db)
        }
        try await queueTaskRelationMutation(
            operation: .removeRelation, taskLocalID: taskLocalID, kind: .subtask,
            otherTaskLocalID: otherTaskRow.localID, in: fixture,
        )

        let task = try await fixture.repository.fetchTask(id: created.id)

        #expect(task.subtasks.isEmpty)
    }
}

extension OfflineTaskRepositoryTests {
    @Test func `draft survives reopening storage and offline task ID resolution`() async throws {
        let directory = temporaryDirectory()
        let fixture = try await makeRepository(online: false, directory: directory)
        let created = try await fixture.repository.create(
            VikunjaTask(id: 0, title: "Task", description: "<p>Original</p>", projectID: fixture.project),
        )
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        let draft = TaskDescriptionDraft(originalHTML: created.description, html: "<p>Draft</p>", updatedAt: date)
        try await fixture.repository.replaceDescriptionDraft(draft, previousRevision: nil, for: created.id)
        #expect(try await fixture.repository.fetchTask(id: created.id).description == created.description)
        let queued = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(queued.map(\.operation) == [.create])

        let reopenedStore = try LocalStore(directory: directory)
        let reopened = OfflineTaskRepository(
            localStore: reopenedStore, accountID: fixture.accountID, syncRequester: fixture.syncRequester,
        )
        #expect(try await reopened.descriptionDraft(for: created.id) == draft)
        #expect(try await reopened.descriptionDraft(for: created.id)?.updatedAt == date)
        await fixture.reachability.setReachable(true)
        await fixture.syncRequester.requestSync()
        let remote = try #require(fixture.network.tasks.first)
        #expect(remote.description == created.description)
        #expect(try await reopened.descriptionDraft(for: remote.id) == draft)

        let snapshot = try await fixture.store.read { db in try AccountSnapshot(accountID: fixture.accountID, db: db) }
        try await fixture.store.replaceAccount(accountID: fixture.accountID, with: snapshot)
        #expect(try await reopened.descriptionDraft(for: remote.id) == draft)
    }

    @Test func `save queues the description with the latest task fields and retries on reconnect`() async throws {
        let fixture = try await makeRepository(online: true)
        let created = try await fixture.repository.create(
            VikunjaTask(id: 0, title: "Task", description: "<p>Original</p>", projectID: fixture.project),
        )
        await fixture.reachability.setReachable(false)
        let draft = TaskDescriptionDraft(originalHTML: created.description, html: "<p><b>New</b>  text</p>")
        try await fixture.repository.replaceDescriptionDraft(draft, previousRevision: nil, for: created.id)
        var updatedTitle = created
        updatedTitle.title = "Renamed while editor was open"
        _ = try await fixture.repository.update(updatedTitle)

        let saved = try await fixture.repository.saveDescriptionDraft(
            draft, replacing: created.description, for: created.id,
        )
        #expect(saved.title == updatedTitle.title)
        #expect(saved.description == draft.html)
        #expect(try await fixture.repository.descriptionDraft(for: created.id) == nil)
        #expect(fixture.network.updatedTasks.isEmpty)
        let pending = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(pending.map(\.status) == [.pending])

        fixture.network.updateError = VikunjaError.network("unavailable")
        await fixture.reachability.setReachable(true)
        await fixture.syncRequester.requestSync()
        let failed = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(failed.map(\.status) == [.failed])
        #expect(failed.first?.payload == pending.first?.payload)

        fixture.network.updateError = nil
        await fixture.syncRequester.requestSync()
        #expect(fixture.network.updatedTasks.map(\.description) == [draft.html])
        #expect(fixture.network.updatedTasks.map(\.title) == [updatedTitle.title])
        let remaining = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(remaining.isEmpty)
    }

    @Test func `stale save and discard cannot remove a newer revision or overwrite the task`() async throws {
        let fixture = try await makeRepository(online: false)
        let created = try await fixture.repository.create(
            VikunjaTask(id: 0, title: "Task", description: "Original", projectID: fixture.project),
        )
        let old = TaskDescriptionDraft(originalHTML: created.description, html: "Old edit")
        let latest = TaskDescriptionDraft(originalHTML: created.description, html: nil)
        try await fixture.repository.replaceDescriptionDraft(old, previousRevision: nil, for: created.id)
        try await fixture.repository.replaceDescriptionDraft(latest, previousRevision: old.revision, for: created.id)
        await #expect(throws: TaskDescriptionDraftError.draftChanged) {
            try await fixture.repository.replaceDescriptionDraft(nil, previousRevision: old.revision, for: created.id)
        }
        await #expect(throws: TaskDescriptionDraftError.draftChanged) {
            try await fixture.repository.saveDescriptionDraft(old, replacing: old.originalHTML, for: created.id)
        }
        #expect(try await fixture.repository.descriptionDraft(for: created.id) == latest)
        #expect(try await fixture.repository.fetchTask(id: created.id).description == created.description)

        var current = created
        current.description = "Newer description"
        _ = try await fixture.repository.update(current)
        await #expect(throws: TaskDescriptionDraftError.descriptionChanged(currentHTML: "Newer description")) {
            try await fixture.repository.saveDescriptionDraft(latest, replacing: latest.originalHTML, for: created.id)
        }
        #expect(try await fixture.repository.descriptionDraft(for: created.id) == latest)
        #expect(try await fixture.repository.fetchTask(id: created.id).description == "Newer description")

        let saved = try await fixture.repository.saveDescriptionDraft(
            latest, replacing: current.description, for: created.id,
        )
        #expect(saved.description == nil)
        #expect(try await fixture.repository.descriptionDraft(for: created.id) == nil)
        let queue = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        #expect(queue.map(\.operation) == [.create])
    }

    @Test func `a first description saves after the new task syncs while the editor is open`() async throws {
        let fixture = try await makeRepository(online: false)
        let created = try await fixture.repository.create(
            VikunjaTask(id: 0, title: "Task", projectID: fixture.project),
        )
        #expect(created.description == nil)
        let draft = TaskDescriptionDraft(originalHTML: created.description, html: "<p>This is a test</p>")
        try await fixture.repository.replaceDescriptionDraft(draft, previousRevision: nil, for: created.id)

        await fixture.reachability.setReachable(true)
        await fixture.syncRequester.requestSync()
        let synced = try await fixture.repository.fetchTask(id: created.id)
        #expect(synced.id.remoteValue != nil)
        #expect(synced.description?.isEmpty == true)

        let saved = try await fixture.repository.saveDescriptionDraft(
            draft, replacing: draft.originalHTML, for: created.id,
        )
        #expect(saved.description == draft.html)
        #expect(try await fixture.repository.descriptionDraft(for: created.id) == nil)
        #expect(fixture.network.updatedTasks.map(\.description) == [draft.html])
    }

    @Test(arguments: [nil, "", "<p></p>"] as [String?], [nil, "", "<p></p>"] as [String?])
    func `empty descriptions never conflict with each other`(original: String?, current: String?) async throws {
        let fixture = try await makeRepository(online: false)
        let created = try await fixture.repository.create(
            VikunjaTask(id: 0, title: "Task", description: current, projectID: fixture.project),
        )
        let draft = TaskDescriptionDraft(originalHTML: original, html: "<p>New</p>")
        try await fixture.repository.replaceDescriptionDraft(draft, previousRevision: nil, for: created.id)

        let saved = try await fixture.repository.saveDescriptionDraft(draft, replacing: original, for: created.id)

        #expect(saved.description == draft.html)
    }

    @Test func `text added elsewhere to an empty description still conflicts`() async throws {
        let fixture = try await makeRepository(online: false)
        let created = try await fixture.repository.create(
            VikunjaTask(id: 0, title: "Task", projectID: fixture.project),
        )
        let draft = TaskDescriptionDraft(originalHTML: nil, html: "<p>Mine</p>")
        try await fixture.repository.replaceDescriptionDraft(draft, previousRevision: nil, for: created.id)
        var edited = created
        edited.description = "<p>Theirs</p>"
        _ = try await fixture.repository.update(edited)

        await #expect(throws: TaskDescriptionDraftError.descriptionChanged(currentHTML: "<p>Theirs</p>")) {
            try await fixture.repository.saveDescriptionDraft(draft, replacing: nil, for: created.id)
        }
        #expect(try await fixture.repository.descriptionDraft(for: created.id) == draft)
        #expect(try await fixture.repository.fetchTask(id: created.id).description == "<p>Theirs</p>")
    }

    @Test func `text cleared elsewhere still conflicts`() async throws {
        let fixture = try await makeRepository(online: false)
        let created = try await fixture.repository.create(
            VikunjaTask(id: 0, title: "Task", description: "<p>Original</p>", projectID: fixture.project),
        )
        let draft = TaskDescriptionDraft(originalHTML: created.description, html: "<p>Mine</p>")
        try await fixture.repository.replaceDescriptionDraft(draft, previousRevision: nil, for: created.id)
        var edited = created
        edited.description = ""
        _ = try await fixture.repository.update(edited)

        await #expect(throws: TaskDescriptionDraftError.descriptionChanged(currentHTML: "")) {
            try await fixture.repository.saveDescriptionDraft(draft, replacing: draft.originalHTML, for: created.id)
        }
    }

    @Test func `server conflict on reconnect leaves the saved description in Pending Sync`() async throws {
        let fixture = try await makeRepository(online: true)
        let created = try await fixture.repository.create(
            VikunjaTask(id: 0, title: "Task", description: "Original", projectID: fixture.project),
        )
        await fixture.reachability.setReachable(false)
        let draft = TaskDescriptionDraft(originalHTML: created.description, html: "Local edit")
        try await fixture.repository.replaceDescriptionDraft(draft, previousRevision: nil, for: created.id)
        _ = try await fixture.repository.saveDescriptionDraft(draft, replacing: draft.originalHTML, for: created.id)

        fixture.network.tasks[0].description = "Newer server description"
        fixture.network.tasks[0].updated = Date().addingTimeInterval(60)
        await fixture.reachability.setReachable(true)
        await fixture.syncRequester.requestSync()

        let queue = try await fixture.store.read { db in try MutationQueueRecord.fetchAll(db) }
        let conflict = try #require(queue.first)
        #expect(conflict.needsConflictResolution)
        let pending = try KanbanLocalMutations.decode(TaskCreateOrUpdatePayload.self, item: conflict)
        #expect(pending.description == draft.html)
        #expect(try await fixture.repository.fetchTask(id: created.id).description == "Newer server description")
        #expect(try await fixture.repository.descriptionDraft(for: created.id) == nil)
    }

    @Test func `drafts are isolated when two accounts have the same remote task ID`() async throws {
        let fixture = try await makeRepository(online: true)
        let task = try await fixture.repository.create(
            VikunjaTask(id: 0, title: "Task", projectID: fixture.project),
        )
        let remoteID = try #require(task.id.remoteValue)
        let otherAccount = UUID()
        let otherProject = try await seedProject(in: fixture.store, accountID: otherAccount)
        let otherTask = TaskRecord(
            localID: UUID(), accountID: otherAccount, remoteID: remoteID, title: "Other", description: nil,
            isDone: false, dueDate: nil, priority: 0, projectLocalID: otherProject.localID, serverUpdatedAt: nil,
        )
        try await fixture.store.write { db in try otherTask.insert(db) }
        let other = OfflineTaskRepository(
            localStore: fixture.store, accountID: otherAccount, syncRequester: fixture.syncRequester,
        )
        let draft = TaskDescriptionDraft(originalHTML: nil, html: "Private draft")
        try await fixture.repository.replaceDescriptionDraft(draft, previousRevision: nil, for: task.id)
        #expect(try await other.descriptionDraft(for: task.id) == nil)

        let otherDraft = TaskDescriptionDraft(originalHTML: nil, html: "Other account")
        try await other.replaceDescriptionDraft(otherDraft, previousRevision: nil, for: task.id)
        #expect(try await fixture.repository.descriptionDraft(for: task.id) == draft)
        #expect(try await other.descriptionDraft(for: task.id) == otherDraft)
    }
}

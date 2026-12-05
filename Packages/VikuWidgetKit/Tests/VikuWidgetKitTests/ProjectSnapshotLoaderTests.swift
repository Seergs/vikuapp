import Foundation
import Testing
import VikunjaCore
import VikunjaPersistence
@testable import VikuWidgetKit

struct ProjectSnapshotLoaderTests {
    private static let now = Calendar.current.date(
        bySettingHour: 12, minute: 0, second: 0, of: Date(),
    ) ?? Date()

    @Test func `selection preserves the account when server project IDs overlap`() async throws {
        var work = TestSupport.account()
        work.displayName = "Work"
        let home = TestSupport.account()
        let accounts = FakeAccountStore(account: work)
        try await accounts.addAccount(home, token: "test")
        let workProject = Project(id: .remote(5), title: "Work projects")
        let homeProject = Project(id: .remote(5), title: "Home projects")
        let sources = ProjectWidgetSources(
            projects: [work.id: [workProject], home.id: [homeProject]],
            snapshots: [
                work.id: snapshot(tasks: [task(1, projectID: 5)]),
                home.id: snapshot(tasks: [task(2, projectID: 5)]),
            ],
        )
        let loader = makeLoader(accounts: accounts, sources: sources)
        let choices = try await loader.choices()
        #expect(Set(choices.map(\.selection.id)).count == 2)
        let selection = try #require(choices.first(where: { $0.projectName == workProject.title })?.selection)
        #expect(ProjectWidgetSelection(id: selection.id) == selection)
        guard case let .content(content) = await loader.loadState(for: selection, allowSync: false) else {
            Issue.record("Expected content for the selected account")
            return
        }
        #expect(content.title == workProject.title)
        #expect(content.connectionName == "Work")
        #expect(content.selection?.accountID == work.id)
        #expect(content.tasks.map(\.id) == [1])
        #expect(await sources.readAccountIDs == [work.id])

        try await accounts.removeAccount(id: home.id)
        guard case let .content(singleConnection) = await loader.loadState(for: selection, allowSync: false) else {
            Issue.record("Expected the same project with one connection")
            return
        }
        #expect(singleConnection.connectionName == nil)
        #expect(singleConnection.title == workProject.title)
    }

    @Test func `only synced unarchived real projects are offered`() async throws {
        let account = TestSupport.account()
        let sources = ProjectWidgetSources(projects: [
            account.id: [
                Project(id: .remote(5), title: "Real project", isFavorite: true),
                Project(id: .remote(8), title: "Direct subproject", parentProjectID: .remote(5)),
                Project(id: .remote(7), title: "Archived", isArchived: true),
                Project(id: .remote(-1), title: "Favorites"),
                Project(id: .remote(-2), title: "Filter"),
                Project(id: .local(UUID()), title: "Local only"),
            ],
        ])
        let choices = try await makeLoader(accounts: FakeAccountStore(account: account), sources: sources).choices()
        #expect(Set(choices.map(\.selection.projectID)) == [5, 8])
        #expect(await sources.readAccountIDs.isEmpty)
    }

    @Test func `pending list includes far future and undated tasks and excludes child and completed tasks`() async {
        let account = TestSupport.account()
        let project = Project(id: .remote(5), title: "Studio", hexColor: "196AFF")
        let child = Project(id: .remote(6), title: "Print", parentProjectID: project.id)
        let selection = ProjectWidgetSelection(accountID: account.id, projectID: 5)
        let future = Self.now.addingTimeInterval(86400 * 20)
        let overdue = Self.now.addingTimeInterval(-86400)
        let tasks = [
            task(9, projectID: 5), task(7, projectID: 5, dueDate: future),
            task(5, projectID: 5, dueDate: Self.now), task(2, projectID: 5, dueDate: overdue),
            task(3, projectID: 5, dueDate: Self.now), task(1, projectID: 5, dueDate: overdue, isDone: true),
            task(4, projectID: 6, dueDate: Self.now),
        ] + (20 ... 27).map { task($0, projectID: 5) }
        let sources = ProjectWidgetSources(
            projects: [account.id: [project, child]],
            snapshots: [account.id: snapshot(tasks: tasks, pending: true)],
        )
        let loader = makeLoader(accounts: FakeAccountStore(account: account), sources: sources)
        guard case let .content(content) = await loader.loadState(for: selection, allowSync: true) else {
            Issue.record("Expected cached project content")
            return
        }
        #expect(content.tasks.map(\.id) == [2, 3, 5, 7, 9] + Array(20 ... 27))
        #expect(content.tasks.first?.isOverdue == true)
        #expect(content.tasks.first?.dueDate == overdue)
        #expect(content.tasks.dropFirst().allSatisfy { !$0.isOverdue })
        #expect(content.pendingCount == 13)
        #expect(content.hasPendingChanges)
        #expect(content.colorHex == project.hexColor)
        #expect(await sources.syncAccountIDs.isEmpty)
    }

    @Test(arguments: [(12, 11), (10, 9), (13, 13), (15, 13), (1, 0), (0, 0)])
    func `visible tasks reserve space for the overflow count only when needed`(slots: Int, expected: Int) {
        let project = Project(id: .remote(5), title: "Studio")
        let content = ProjectWidgetContent.make(
            selection: ProjectWidgetSelection(accountID: UUID(), projectID: 5),
            project: project,
            snapshot: snapshot(tasks: (1 ... 13).map { task($0, projectID: 5) }),
            now: Self.now,
            isStale: false,
        )
        #expect(content.rowsThatFit(in: slots) == expected)
    }

    @Test func `deleted or archived project cannot fall back to another project or account`() async throws {
        let account = TestSupport.account()
        let otherAccount = TestSupport.account()
        let accounts = FakeAccountStore(account: account)
        try await accounts.addAccount(otherAccount, token: "test")
        let sources = ProjectWidgetSources(
            projects: [
                account.id: [Project(id: .remote(5), title: "Archived", isArchived: true)],
                otherAccount.id: [Project(id: .remote(5), title: "Other")],
            ],
            snapshots: [account.id: snapshot(tasks: [])],
        )
        let loader = makeLoader(accounts: accounts, sources: sources)
        let archived = ProjectWidgetSelection(accountID: account.id, projectID: 5)
        let deleted = ProjectWidgetSelection(accountID: account.id, projectID: 6)
        guard case .projectUnavailable = await loader.loadState(for: archived, allowSync: false),
              case .projectUnavailable = await loader.loadState(for: deleted, allowSync: false) else {
            Issue.record("Expected unavailable project for both selections")
            return
        }
        try await accounts.removeAccount(id: account.id)
        guard case .accountRemoved = await loader.loadState(for: archived, allowSync: true) else {
            Issue.record("Expected removed account even while its cache still exists")
            return
        }
        #expect(await sources.readAccountIDs == [account.id, account.id])
        #expect(await sources.syncAccountIDs.isEmpty)
    }

    @Test func `gallery reads are local and failed sync preserves the pinned account cache`() async throws {
        let account = TestSupport.account()
        let accounts = FakeAccountStore(account: account)
        try await accounts.addAccount(TestSupport.account(), token: "test")
        let sources = ProjectWidgetSources(
            projects: [account.id: [Project(id: .remote(5), title: "Studio")]],
            snapshots: [account.id: snapshot(tasks: [], lastPulledAt: Self.now.addingTimeInterval(-3600))],
        )
        let loader = makeLoader(accounts: accounts, sources: sources)
        let selection = ProjectWidgetSelection(accountID: account.id, projectID: 5)
        guard case let .content(preview) = await loader.loadState(for: selection, allowSync: false) else {
            Issue.record("Expected gallery content from cache")
            return
        }
        #expect(preview.tasks.isEmpty)
        #expect(await sources.syncAccountIDs.isEmpty)
        guard case let .content(offline) = await loader.loadState(for: selection, allowSync: true) else {
            Issue.record("Expected saved content after failed sync")
            return
        }
        #expect(offline.isStale)
        #expect(await sources.syncAccountIDs == [account.id])
    }

    @Test func `unconfigured and first sync states stay distinct`() async {
        let account = TestSupport.account()
        let sources = ProjectWidgetSources()
        let loader = makeLoader(accounts: FakeAccountStore(account: account), sources: sources)
        guard case .selectProject = await loader.loadState(for: nil, allowSync: true),
              case .waitingForSync = await loader.loadState(
                  for: ProjectWidgetSelection(accountID: account.id, projectID: 5), allowSync: false,
              ) else {
            Issue.record("Expected setup and first sync states")
            return
        }
        #expect(await sources.syncAccountIDs.isEmpty)
    }

    private func makeLoader(accounts: FakeAccountStore, sources: ProjectWidgetSources) -> ProjectSnapshotLoader {
        ProjectSnapshotLoader(
            accountStore: accounts, localSnapshotProvider: sources, fetchProjects: { await sources.projects(for: $0) },
            now: { Self.now }, synchronize: { try await sources.synchronize($0) },
        )
    }

    private func snapshot(
        tasks: [VikunjaTask], lastPulledAt: Date? = Self.now, pending: Bool = false,
    ) -> LocalTaskSnapshot {
        LocalTaskSnapshot(tasks: tasks, projects: [], lastPulledAt: lastPulledAt, hasPendingChanges: pending)
    }

    private func task(_ id: Int, projectID: Int, dueDate: Date? = nil, isDone: Bool = false) -> VikunjaTask {
        VikunjaTask(id: .remote(id), title: "Task \(id)", isDone: isDone, dueDate: dueDate, projectID: .remote(projectID))
    }
}

private actor ProjectWidgetSources: WidgetLocalTaskSnapshotProviding {
    let projectsByAccount: [UUID: [Project]]
    let snapshots: [UUID: LocalTaskSnapshot]
    private(set) var readAccountIDs: [UUID] = []
    private(set) var syncAccountIDs: [UUID] = []

    init(projects: [UUID: [Project]] = [:], snapshots: [UUID: LocalTaskSnapshot] = [:]) {
        self.projectsByAccount = projects
        self.snapshots = snapshots
    }

    func projects(for accountID: UUID) -> [Project] {
        projectsByAccount[accountID] ?? []
    }

    func loadSnapshot(accountID: UUID?) -> LocalTaskSnapshot? {
        guard let accountID else { return nil }
        readAccountIDs.append(accountID)
        return snapshots[accountID]
    }

    func synchronize(_ accountID: UUID) throws {
        syncAccountIDs.append(accountID)
        throw VikunjaError.network("offline")
    }
}

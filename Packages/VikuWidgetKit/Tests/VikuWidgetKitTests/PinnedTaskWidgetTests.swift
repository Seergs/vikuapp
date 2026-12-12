import Foundation
import Testing
import VikunjaCore
import VikunjaPersistence
@testable import VikuWidgetKit

struct PinnedTaskWidgetTests {
    private static let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()

    @Test func `pinned widgets scope snapshots and offline refreshes to their connections`() async throws {
        let work = try InstanceAccount(displayName: "Work", baseURL: #require(URL(string: "https://work.example.com")))
        let personal = try InstanceAccount(displayName: "Personal", baseURL: #require(URL(string: "https://personal.example.com")))
        let store = FakeAccountStore(account: work)
        try await store.addAccount(personal, token: "personal")
        let cache = ConnectionSnapshots(values: [
            work.id: Self.snapshot(title: "Work task"),
            personal.id: Self.snapshot(title: "Personal task"),
        ])
        let today = TodaySnapshotLoader(
            accountStore: store, localSnapshotProvider: cache, now: { Self.now },
            synchronize: { id in
                #expect(id == work.id)
                throw VikunjaError.offline
            },
        )
        let calendar = CalendarSnapshotLoader(
            accountStore: store, localSnapshotProvider: cache, now: { Self.now },
            synchronize: { id in
                #expect(id == personal.id)
                throw VikunjaError.offline
            },
        )

        try await store.setActiveAccount(id: work.id)
        guard case let .content(personalContent) = await calendar.loadState(accountID: personal.id) else {
            Issue.record("Expected pinned Calendar content")
            return
        }
        #expect(personalContent.accountID == personal.id.uuidString)
        #expect(personalContent.todayTasks.map(\.title) == ["Personal task"])
        #expect(personalContent.showsConnectionName)

        try await store.setActiveAccount(id: personal.id)
        guard case let .content(workContent) = await today.loadState(accountID: work.id),
              case let .content(activeContent)? = await today.loadLocalState() else {
            Issue.record("Expected pinned and unconfigured Today content")
            return
        }
        #expect(workContent.accountID == work.id.uuidString)
        #expect(workContent.tasks.map(\.title) == ["Work task"])
        #expect(activeContent.tasks.map(\.title) == ["Personal task"])

        try await store.removeAccount(id: work.id)
        #expect(await today.loadState(accountID: work.id) == .accountRemoved)
        #expect(await calendar.loadLocalState(accountID: work.id) == .accountRemoved)
        guard case let .content(remainingContent)? = await calendar.loadLocalState(accountID: personal.id) else {
            Issue.record("Expected remaining connection's content")
            return
        }
        #expect(!remainingContent.showsConnectionName)
    }

    private static func snapshot(title: String) -> LocalTaskSnapshot {
        LocalTaskSnapshot(
            tasks: [VikunjaTask(id: 1, title: title, dueDate: now, projectID: 1)],
            projects: [Project(id: 1, title: "Inbox")],
            lastPulledAt: now.addingTimeInterval(-3600),
            hasPendingChanges: false,
        )
    }
}

private struct ConnectionSnapshots: WidgetLocalTaskSnapshotProviding {
    let values: [UUID: LocalTaskSnapshot]

    func loadSnapshot(accountID: UUID?) async -> LocalTaskSnapshot? {
        accountID.flatMap { values[$0] }
    }
}

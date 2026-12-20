import XCTest

/// Offline work against a real server: the device reports no connectivity
/// through the control channel while the server stays up, so anything that
/// reaches the server before reconnecting is a bug.
@MainActor
final class RealServerOfflineTests: XCTestCase {
    func testOfflineChangesSurviveRelaunchAndUploadOnceOnReconnect() async throws {
        continueAfterFailure = false
        let session = try await RealServerSession.start(controlled: true)
        defer { session.terminate() }
        let control = try session.control()
        let project = try await session.createProject()
        let seeded = try await session.createTask(
            title: "Real server: finish offline", dueDate: RealServerSession.endOfToday(), projectID: project.id,
        )
        let created = "Real server: created offline"
        let today = session.signIn()
        today.showTodayTasks()
        today.assertTaskVisible(seeded.title)

        try await control.setOnline(false)
        let quickAdd = AppPage(app: session.app).openQuickAdd()
        quickAdd.enterTitle(created)
        quickAdd.selectToday()
        quickAdd.submit()
        today.assertTaskVisible(created)
        let detail = today.openTask(seeded.title)
        detail.completeTask()
        _ = detail.backToToday()

        let whileOffline = try await session.tasks()
        XCTAssertFalse(whileOffline.contains { $0.title == created }, "A task created offline reached the server")
        XCTAssertEqual(
            whileOffline.first { $0.id == seeded.id }?.done, false, "An offline completion reached the server",
        )

        let relaunched = session.application.relaunch(offline: true)
        relaunched.showTodayTasks()
        relaunched.assertTaskVisible(created)

        try await control.setOnline(true)
        let synced = try await session.waitForServer(
            "the offline changes to upload",
            read: { try await session.tasks() },
            until: { tasks in
                tasks.contains { $0.title == created } && tasks.contains { $0.id == seeded.id && $0.done }
            },
        )
        XCTAssertEqual(synced.filter { $0.title == created }.count, 1, "The offline task was uploaded more than once")
        XCTAssertEqual(synced.count, 2, "Reconnecting created unexpected tasks: \(synced.map(\.title))")
    }

    func testServerEditToTheSameFieldShowsConflictAndKeepsServerValue() async throws {
        continueAfterFailure = false
        let session = try await RealServerSession.start(controlled: true)
        defer { session.terminate() }
        let control = try session.control()
        let project = try await session.createProject()
        let seeded = try await session.createTask(
            title: "Real server: contested priority", dueDate: RealServerSession.endOfToday(), projectID: project.id,
        )
        let today = session.signIn()
        today.showTodayTasks()

        let detail = today.openTask(seeded.title)
        try await control.setOnline(false)
        detail.selectLowPriority()
        // Another device raises the priority while this one is offline.
        try await session.editOnServer(taskID: seeded.id, ["priority": 3])
        try await control.setOnline(true)

        _ = detail.backToToday()
        AppPage(app: session.app).showSettings().openPendingSync()
        XCTAssertTrue(
            session.app.staticTexts["Conflict"].waitForExistence(timeout: 20),
            "Pending Sync never reported the conflicting change",
        )
        let stored = try await session.task(id: seeded.id)
        XCTAssertEqual(stored.priority, 3, "The offline edit overwrote the newer server value")

        _ = AppPage(app: session.app).showToday().openTask(seeded.title)
        let banner = session.app.descendants(matching: .any)["taskDetail.conflictBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "Task detail did not flag the conflict")
    }
}

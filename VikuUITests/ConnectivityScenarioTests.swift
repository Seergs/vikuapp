import XCTest

@MainActor
final class ConnectivityScenarioTests: XCTestCase {
    func testOfflineChecklistEditUpdatesTaskRow() async throws {
        continueAfterFailure = false
        let application = UITestApp(controlled: true)
        defer { application.terminate() }
        let control = try XCTUnwrap(application.control)
        let today = application.launch()
        today.assertFixtureVisible()
        let page = AppPage(app: application.app)
        page.assertChecklistProgress("1 of 2")

        try await control.setOnline(false)
        let detail = today.openTask("UI Test: Plan today")
        detail.checkDescriptionItem("Send agenda")
        detail.backToToday().assertTaskVisible("UI Test: Plan today")
        page.assertChecklistProgress("2 of 2")
    }

    func testOfflineCreationSurvivesRelaunchAndUploadsOnceOnReconnect() async throws {
        continueAfterFailure = false
        let application = UITestApp(controlled: true)
        defer { application.terminate() }
        let control = try XCTUnwrap(application.control)
        let title = "UI Test: Created offline"
        application.launch().assertFixtureVisible()

        try await control.setOnline(false)
        let navigation = AppPage(app: application.app)
        let project = navigation.showProjects().openProject(id: 1, title: "UI Test Project")
        let quickAdd = navigation.openQuickAdd()
        quickAdd.enterTitle(title)
        quickAdd.selectToday()
        quickAdd.submit()
        project.assertTaskVisible(title)
        let offlineState = try await control.tasks()
        XCTAssertEqual(offlineState.attempts(for: .createTask), 0)

        application.relaunch(offline: true).assertFixtureVisible()
        let reopened = navigation.showProjects().openProject(id: 1, title: "UI Test Project")
        reopened.assertTaskVisible(title)
        try await control.setOnline(true)
        let uploaded = try await control.waitForTasks { $0.applied(.createTask) == 1 }
        let remote = try XCTUnwrap(uploaded.records.first { $0.title == title })
        XCTAssertEqual(remote.projectID, 1)
        XCTAssertEqual(uploaded.attempts(for: .createTask), 1)
        let syncedTitle = application.app.staticTexts["task.remote.\(remote.id).title"]
        XCTAssertTrue(syncedTitle.waitForExistence(timeout: 10))
        XCTAssertEqual(syncedTitle.label, title)

        application.relaunch().assertFixtureVisible()
        navigation.showProjects().openProject(id: 1, title: "UI Test Project").assertTaskVisible(title)
        let relaunched = try await control.tasks()
        XCTAssertEqual(relaunched.attempts(for: .createTask), 1)
        XCTAssertEqual(relaunched.applied(.createTask), 1)
        XCTAssertEqual(relaunched.records.filter { $0.title == title }.count, 1)
    }

    func testInterruptedUploadLeavesAcceptedTaskQueuedForRetry() async throws {
        continueAfterFailure = false
        let application = UITestApp(controlled: true)
        defer { application.terminate() }
        let control = try XCTUnwrap(application.control)
        let title = "UI Test: Interrupted upload"
        application.launch().assertFixtureVisible()
        try await control.setFault(.createTask, delayMilliseconds: 30000)

        let quickAdd = AppPage(app: application.app).openQuickAdd()
        quickAdd.enterTitle(title)
        quickAdd.selectToday()
        quickAdd.submit()
        let inFlight = try await control.waitForTasks { $0.attempts(for: .createTask) == 1 }
        XCTAssertEqual(inFlight.applied(.createTask), 0)

        let today = application.relaunch(offline: true)
        today.showTodayTasks()
        today.assertTaskVisible(title)
        let interrupted = try await control.tasks()
        XCTAssertEqual(interrupted.attempts(for: .createTask), 1)
        XCTAssertEqual(interrupted.applied(.createTask), 0)

        try await control.setOnline(true)
        let retried = try await control.waitForTasks { $0.applied(.createTask) == 1 }
        XCTAssertEqual(retried.attempts(for: .createTask), 2)
        XCTAssertEqual(retried.records.filter { $0.title == title }.count, 1)
    }

    func testBackgroundedUploadRetriesOnceWhenVikuReturnsToForeground() async throws {
        continueAfterFailure = false
        let application = UITestApp(controlled: true)
        defer { application.terminate() }
        let control = try XCTUnwrap(application.control)
        let title = "UI Test: Backgrounded upload"
        application.launch().assertFixtureVisible()
        try await control.setFault(.createTask, delayMilliseconds: 30000)

        let quickAdd = AppPage(app: application.app).openQuickAdd()
        quickAdd.enterTitle(title)
        quickAdd.selectToday()
        quickAdd.submit()
        let inFlight = try await control.waitForTasks { $0.attempts(for: .createTask) == 1 }
        XCTAssertEqual(inFlight.applied(.createTask), 0)
        // The pending request already captured the delay. The next attempt can finish immediately.
        try await control.setFault(.createTask)

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(application.app.wait(for: .runningBackground, timeout: 5)
            || application.app.state == .runningBackgroundSuspended)
        application.app.activate()

        let uploaded = try await control.waitForTasks { $0.applied(.createTask) == 1 }
        XCTAssertEqual(uploaded.attempts(for: .createTask), 2)
        XCTAssertEqual(uploaded.records.filter { $0.title == title }.count, 1)
    }

    func testRemoteEditConflictsWithQueuedChangeToSameField() async throws {
        continueAfterFailure = false
        let application = UITestApp(controlled: true)
        defer { application.terminate() }
        let control = try XCTUnwrap(application.control)
        let today = application.launch()
        today.assertFixtureVisible()
        try await control.setOnline(false)

        let detail = today.openTask("UI Test: Plan today")
        let banner = application.app.descendants(matching: .any)["taskDetail.conflictBanner"]
        XCTAssertFalse(banner.exists)
        detail.selectLowPriority()
        try await control.editRemotePriority(taskID: 1, priority: 2)
        try await control.setOnline(true)

        _ = detail.backToToday()
        showPendingSync(in: application.app)
        XCTAssertTrue(application.app.staticTexts["Conflict"].waitForExistence(timeout: 10))
        let snapshot = try await control.tasks()
        XCTAssertEqual(snapshot.records.first { $0.id == 1 }?.priority, 2)
        XCTAssertEqual(snapshot.attempts(for: .updateTask), 0)

        _ = AppPage(app: application.app).showToday().openTask("UI Test: Plan today")
        XCTAssertTrue(banner.waitForExistence(timeout: 5))
    }

    func testRemoteDeletionKeepsOfflineTextAvailableForReviewAndDiscard() async throws {
        continueAfterFailure = false
        let application = UITestApp(controlled: true)
        defer { application.terminate() }
        let control = try XCTUnwrap(application.control)
        let app = application.app
        let today = application.launch()
        today.assertFixtureVisible()
        try await control.setOnline(false)
        let detail = today.openTask("UI Test: Plan today")
        detail.checkDescriptionItem("Send agenda")
        _ = detail.backToToday()
        try await control.removeRemoteTask(taskID: 1)
        try await control.setOnline(true)

        showPendingSync(in: app)
        let review = app.buttons["Review changes"]
        XCTAssertTrue(review.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Resolve"].exists)
        XCTAssertFalse(app.buttons["Sync now"].exists)
        review.tap()
        XCTAssertTrue(app.navigationBars["Review changes"].waitForExistence(timeout: 5))
        let savedText = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Send agenda")).firstMatch
        XCTAssertTrue(savedText.exists)
        app.buttons["Done"].tap()

        app.buttons["Discard changes"].tap()
        let confirmation = app.sheets.buttons["Discard changes"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.tap()
        XCTAssertTrue(review.waitForNonExistence(timeout: 5))
        let server = try await control.tasks()
        XCTAssertEqual(server.attempts(for: .createTask), 0)
        XCTAssertEqual(server.attempts(for: .updateTask), 0)
        XCTAssertFalse(server.records.contains { $0.id == 1 })
    }

    func testServerOutageAndUnauthorizedMutationKeepDeviceOnline() async throws {
        continueAfterFailure = false
        let application = UITestApp(controlled: true)
        defer { application.terminate() }
        let control = try XCTUnwrap(application.control)
        let today = application.launch()
        today.assertFixtureVisible()
        try await control.setUnavailable(true)
        let onlineDuringOutage = try await control.isOnline()
        XCTAssertTrue(onlineDuringOutage)
        let title = "UI Test: Rejected upload"
        let app = application.app
        let quickAdd = AppPage(app: app).openQuickAdd()
        quickAdd.enterTitle(title)
        quickAdd.submit()
        today.assertTaskVisible("UI Test: Plan today")

        showPendingSync(in: app)
        let outage = app.staticTexts["Vikunja is temporarily unavailable (HTTP 503)."]
        XCTAssertTrue(outage.waitForExistence(timeout: 10))

        try await control.setUnavailable(false)
        try await control.setFault(.createTask, delayMilliseconds: 1500, failure: .unauthorized)
        let syncNow = app.buttons["Sync now"]
        XCTAssertTrue(syncNow.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        syncNow.tap()
        let rejectedMessage = app.staticTexts["That server rejected the request."]
        XCTAssertTrue(rejectedMessage.waitForExistence(timeout: 10))
        let rejected = try await control.tasks()
        XCTAssertGreaterThanOrEqual(rejected.attempts(for: .createTask), 1)
        XCTAssertEqual(rejected.applied(.createTask), 0)
        XCTAssertFalse(rejected.records.contains { $0.title == title })
        let stillOnline = try await control.isOnline()
        XCTAssertTrue(stillOnline)
    }

    private func showPendingSync(in app: XCUIApplication) {
        _ = AppPage(app: app).showSettings()
        let pending = app.buttons.containing(.staticText, identifier: "Pending Sync").firstMatch
        XCTAssertTrue(pending.waitForExistence(timeout: 5))
        pending.tap()
        XCTAssertTrue(app.navigationBars["Pending Sync"].waitForExistence(timeout: 5))
    }
}

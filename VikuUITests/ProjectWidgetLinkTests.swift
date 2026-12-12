import XCTest

@MainActor
final class ProjectWidgetLinkTests: XCTestCase {
    func testProjectLinkOpensProjectInAnotherConnection() throws {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        launchInSecondConnection(application)

        let app = application.app
        try openLink("project", in: app)
        let project = ProjectPage(app: app, title: "UI Test Project")
        project.assertVisible()
        project.assertTaskVisible("UI Test: Plan today")
    }

    func testQuickAddLinkPreselectsProjectInAnotherConnection() throws {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        launchInSecondConnection(application)

        let app = application.app
        try openLink("quick-add", in: app)
        let quickAdd = QuickAddPage(app: app)
        quickAdd.assertVisible()
        quickAdd.assertSelectedProject("UI Test Project")
    }

    func testTodayAndCalendarLinksOpenTheirTabsInTheWidgetConnection() throws {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        launchInSecondConnection(application)

        let app = application.app
        try openConnectionLink("calendar", in: app)
        let calendar = app.tabBars.buttons["Calendar"]
        XCTAssertTrue(calendar.wait(for: \.isSelected, toEqual: true, timeout: 5))

        try openConnectionLink("today", in: app)
        let home = app.tabBars.buttons["Home"]
        XCTAssertTrue(home.wait(for: \.isSelected, toEqual: true, timeout: 5))
        TodayPage(app: app).assertTaskVisible("UI Test: Plan today")
    }

    func testQuickAddLinkWithoutProjectOpensInTheWidgetConnection() throws {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        launchInSecondConnection(application)

        let app = application.app
        try openConnectionLink("quick-add", in: app)
        let quickAdd = QuickAddPage(app: app)
        quickAdd.assertVisible()
        quickAdd.assertSelectedProject("UI Test Project")
    }

    private func openConnectionLink(_ destination: String, in app: XCUIApplication) throws {
        app.launchEnvironment["VIKU_UI_TEST_MODE"] = "resume"
        let url = try XCTUnwrap(URL(string: "viku-dev://\(destination)?account=00000000-0000-0000-0000-000000000001"))
        app.open(url)
    }

    private func launchInSecondConnection(_ application: UITestApp) {
        application.launch(scenario: .multiAccount).assertFixtureVisible()
        let app = application.app
        let page = AppPage(app: app)
        _ = page.showSettings()
        let connections = app.buttons["Change"]
        XCTAssertTrue(connections.waitForExistence(timeout: 5))
        connections.tap()
        let secondAccount = app.buttons.containing(.staticText, identifier: "UI Test Second Account").firstMatch
        XCTAssertTrue(secondAccount.waitForExistence(timeout: 5))
        secondAccount.tap()
        page.showToday().assertTaskVisible("UI Test: Second account task")
    }

    private func openLink(_ destination: String, in app: XCUIApplication) throws {
        let url = try XCTUnwrap(URL(string: "viku-dev://\(destination)?project=1&account=00000000-0000-0000-0000-000000000001"))
        // Opening the URL can relaunch the app. Keep the active connection and cached projects.
        app.launchEnvironment["VIKU_UI_TEST_MODE"] = "resume"
        app.open(url)
    }
}

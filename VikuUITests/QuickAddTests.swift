import XCTest

@MainActor
final class QuickAddTests: XCTestCase {
    func testCreateFromTodayAppearsTodayAndInDefaultProject() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        today.assertFixtureVisible()
        let navigation = AppPage(app: application.app)
        let title = "UI Test: Daily planning"

        let quickAdd = navigation.openQuickAdd()
        quickAdd.assertSelectedProject("UI Test Project")
        quickAdd.enterTitle(title)
        quickAdd.selectToday()
        quickAdd.submit()

        today.showTodayTasks()
        today.assertTaskVisible(title)
        let project = navigation.showProjects().openProject(id: 1, title: "UI Test Project")
        project.assertTaskVisible(title)
    }

    func testCreateFromProjectUsesContextInsteadOfDefaultProject() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        application.launch().assertFixtureVisible()
        let navigation = AppPage(app: application.app)
        let title = "UI Test: Context capture"
        let project = navigation.showProjects().openProject(id: 2, title: "UI Test Context Project")

        let quickAdd = navigation.openQuickAdd()
        quickAdd.assertSelectedProject("UI Test Context Project")
        quickAdd.enterTitle(title)
        quickAdd.assertNoDueDate()
        quickAdd.submit()

        project.assertTaskVisible(title)
        let defaultProject = project.backToProjects().openProject(id: 1, title: "UI Test Project")
        defaultProject.assertTaskVisible("UI Test: Plan today")
        defaultProject.assertTaskAbsent(title)
        let today = navigation.showToday()
        today.assertFixtureVisible()
        today.assertTaskAbsent(title)
    }

    func testTaskDetailsHideQuickAddAndLeaveTheDefaultProjectForDeepLinks() throws {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        application.launch().assertFixtureVisible()
        let app = application.app
        let navigation = AppPage(app: app)
        let title = "UI Test: Task outside the default project"
        _ = navigation.showProjects().openProject(id: 2, title: "UI Test Context Project")

        let quickAdd = navigation.openQuickAdd()
        quickAdd.assertSelectedProject("UI Test Context Project")
        quickAdd.enterTitle(title)
        quickAdd.selectToday()
        quickAdd.submit()

        let today = navigation.showToday()
        today.showTodayTasks()
        today.assertTaskVisible(title)
        let detail = today.openTask(title)
        let button = app.buttons["quickAdd.open"]
        XCTAssertTrue(button.waitForNonExistence(timeout: 5))

        _ = navigation.showProjects()
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        _ = navigation.showToday()
        detail.assertTaskTitle(title)
        XCTAssertTrue(button.waitForNonExistence(timeout: 5))

        _ = detail.backToToday()
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        _ = today.openTask(title)
        XCTAssertTrue(button.waitForNonExistence(timeout: 5))

        let url = try XCTUnwrap(URL(string: "viku-dev://quick-add"))
        XCUIDevice.shared.system.open(url)
        quickAdd.assertVisible()
        quickAdd.assertSelectedProject("UI Test Project")
        quickAdd.enterTitle("UI Test: Added through a deep link")
        quickAdd.submit()
        detail.assertTaskTitle(title)
    }
}

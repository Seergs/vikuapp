import XCTest

@MainActor
final class RelatedTaskCreationTests: XCTestCase {
    private let parent = "UI Test: Plan today"

    func testCreateSubtaskFromHomeAfterCancelling() async throws {
        continueAfterFailure = false
        let application = UITestApp(controlled: true)
        defer { application.terminate() }
        application.launch().assertFixtureVisible()
        let control = try XCTUnwrap(application.control)
        let page = RelatedTaskPage(app: application.app)

        page.openPicker(for: parent)
        page.create("UI Test: Cancelled").cancel()
        let untouched = try await control.tasks()
        XCTAssertEqual(untouched.attempts(for: .createTask), 0)

        page.openPicker(for: parent)
        try await save("UI Test: Home subtask", from: page, control: control)
    }

    func testLinkedTaskIsDisabledOnlyForAnExistingRelationType() async throws {
        continueAfterFailure = false
        let application = UITestApp(controlled: true)
        defer { application.terminate() }
        application.launch().assertFixtureVisible()
        let control = try XCTUnwrap(application.control)
        let page = RelatedTaskPage(app: application.app)
        let title = "UI Test: Review overdue"
        let candidate = page.candidate(titled: title)

        page.openPicker(for: parent)
        XCTAssertTrue(candidate.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        candidate.tap()
        try await control.waitForTasks { $0.applied(.addRelation) == 1 }

        page.openPicker(for: parent, kind: "Related Tasks")
        XCTAssertTrue(candidate.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertTrue(candidate.label.contains("Already linked (Subtasks)"))
        candidate.tap()
        try await control.waitForTasks { $0.applied(.addRelation) == 2 }

        page.openPicker(for: parent)
        page.assertLinkedTaskIsDisabled(title, kinds: "Subtasks and Related Tasks")
        page.searchForTask(title)
        page.assertLinkedTaskIsDisabled(title, kinds: "Subtasks and Related Tasks")
    }

    func testCreateSubtaskFromProjectList() async throws {
        continueAfterFailure = false
        let application = UITestApp(controlled: true)
        defer { application.terminate() }
        application.launch()
        let control = try XCTUnwrap(application.control)
        let project = AppPage(app: application.app).showProjects().openProject(title: "UI Test Project")
        project.assertTaskVisible(parent)
        let page = RelatedTaskPage(app: application.app)

        page.openPicker(for: parent)
        try await save("UI Test: List subtask", from: page, control: control)
        project.assertTaskVisible("UI Test: List subtask")
    }

    func testCreateSubtaskFromKanban() async throws {
        continueAfterFailure = false
        let application = UITestApp(controlled: true)
        defer { application.terminate() }
        application.launch()
        let app = application.app
        let control = try XCTUnwrap(application.control)
        _ = AppPage(app: app).showProjects().openProject(title: "UI Test Project")
        let kanban = app.buttons["Kanban"]
        XCTAssertTrue(kanban.waitForExistence(timeout: 5))
        kanban.tap()
        XCTAssertTrue(app.staticTexts["Sprint queue"].waitForExistence(timeout: 10))
        let page = RelatedTaskPage(app: app)

        page.openPicker(for: parent)
        try await save("UI Test: Board subtask", from: page, control: control)
    }

    func testSubtaskCreatedOfflineLinksAfterReconnecting() async throws {
        continueAfterFailure = false
        let application = UITestApp(controlled: true)
        defer { application.terminate() }
        application.launch().assertFixtureVisible()
        let control = try XCTUnwrap(application.control)
        let page = RelatedTaskPage(app: application.app)
        try await control.setOnline(false)

        page.openPicker(for: parent)
        page.create("UI Test: Offline subtask").submit()
        let offline = try await control.tasks()
        XCTAssertEqual(offline.attempts(for: .createTask), 0)

        try await control.setOnline(true)
        try await control.waitForTasks { $0.applied(.createTask) == 1 && $0.applied(.addRelation) == 1 }
    }

    private func save(_ title: String, from page: RelatedTaskPage, control: UITestControl) async throws {
        let quickAdd = page.create(title)
        quickAdd.assertSelectedProject("UI Test Project")
        quickAdd.submit()
        try await control.waitForTasks { snapshot in
            snapshot.applied(.addRelation) == 1
                && snapshot.records.contains { $0.title == title && $0.projectID == 1 }
        }
    }
}

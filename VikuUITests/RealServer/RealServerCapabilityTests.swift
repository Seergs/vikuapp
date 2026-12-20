import XCTest

/// Features that depend on the server's API version must follow what the
/// server actually reports, not a hardcoded version.
@MainActor
final class RealServerCapabilityTests: XCTestCase {
    /// Kanban needs API v2 (Vikunja 2.4.0+). On an older server the project
    /// still opens as a list and the board switcher never appears.
    func testKanbanIsOfferedOnlyWhenTheServerSupportsIt() async throws {
        continueAfterFailure = false
        let session = try await RealServerSession.start()
        defer { session.terminate() }
        let expectsAPIV2 = try XCTUnwrap(
            session.server.expectsAPIV2, "Set TEST_RUNNER_VIKU_REAL_SERVER_EXPECTS_API_V2 for the server's profile",
        )
        let project = try await session.createProject(title: "Real server board")
        let task = try await session.createTask(
            title: "Real server: board task", dueDate: RealServerSession.endOfToday(), projectID: project.id,
        )
        session.signIn()

        let page = AppPage(app: session.app).showProjects().openProject(id: project.id, title: project.title)
        page.assertTaskVisible(task.title)

        let kanban = session.app.buttons["Kanban"]
        if expectsAPIV2 {
            XCTAssertTrue(kanban.waitForExistence(timeout: 10), "Kanban was not offered on an API v2 server")
        } else {
            XCTAssertFalse(kanban.waitForExistence(timeout: 5), "Kanban was offered on a server without API v2")
        }
    }
}

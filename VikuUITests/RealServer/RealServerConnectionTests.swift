import XCTest

@MainActor
final class RealServerConnectionTests: XCTestCase {
    func testPasswordSignInShowsTasksStoredOnTheServer() async throws {
        continueAfterFailure = false
        let session = try await RealServerSession.start()
        defer { session.terminate() }
        let project = try await session.createProject()
        let task = try await session.createTask(
            title: "Real server: plan today", dueDate: RealServerSession.endOfToday(), projectID: project.id,
        )

        session.signIn().showTodayTasks()

        let title = session.app.staticTexts["task.remote.\(task.id).title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20), "The server's task never appeared on Home")
        XCTAssertEqual(title.label, task.title)
    }
}

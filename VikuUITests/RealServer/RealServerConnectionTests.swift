import XCTest

/// End-to-end checks against a disposable Vikunja server started by
/// `scripts/real_server.sh` (see "Running real-server UI tests" in
/// ARCHITECTURE.md). Without `VIKU_REAL_SERVER_URL` they are skipped.
@MainActor
final class RealServerConnectionTests: XCTestCase {
    private static let calendar = Calendar.current

    func testPasswordSignInShowsTasksStoredOnTheServer() async throws {
        continueAfterFailure = false
        let server = try RealServerAPI.fromEnvironment()
        let account = try await server.registerAccount()
        let project = try await server.createProject(title: "Real server project", as: account)
        let task = try await server.createTask(
            title: "Real server: plan today", dueDate: Self.endOfToday(), projectID: project.id, as: account,
        )

        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launchRealServer().connect(
            name: "Real server", url: server.baseURL, username: account.username, password: account.password,
        )

        today.showTodayTasks()
        let title = application.app.staticTexts["task.remote.\(task.id).title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20), "The server's task never appeared on Home")
        XCTAssertEqual(title.label, task.title)
    }

    /// Late enough to stay "today" whenever the suite runs, without crossing
    /// midnight.
    private static func endOfToday() -> Date {
        calendar.date(bySettingHour: 23, minute: 59, second: 0, of: Date()) ?? Date()
    }
}

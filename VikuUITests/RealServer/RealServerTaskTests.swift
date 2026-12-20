import XCTest

/// Task changes made in the app must reach the server exactly once.
@MainActor
final class RealServerTaskTests: XCTestCase {
    func testQuickAddCreatesExactlyOneTaskOnTheServer() async throws {
        continueAfterFailure = false
        let session = try await RealServerSession.start()
        defer { session.terminate() }
        let title = "Real server: created in the app"
        let today = session.signIn()

        let quickAdd = AppPage(app: session.app).openQuickAdd()
        quickAdd.enterTitle(title)
        quickAdd.selectToday()
        quickAdd.submit()

        let tasks = try await session.waitForServer(
            "the new task to be stored",
            read: { try await session.tasks() },
            until: { $0.contains { $0.title == title } },
        )
        let created = tasks.filter { $0.title == title }
        XCTAssertEqual(created.count, 1, "Quick add stored \(created.count) copies of the task")
        XCTAssertEqual(created.first?.done, false)

        // The row switches to the server's id once the create has synced.
        today.showTodayTasks()
        let id = try XCTUnwrap(created.first?.id)
        let row = session.app.staticTexts["task.remote.\(id).title"]
        XCTAssertTrue(row.waitForExistence(timeout: 20), "Home never showed the synced task")
        XCTAssertEqual(row.label, title)
    }

    func testRenamingAndCompletingATaskUpdatesTheServer() async throws {
        continueAfterFailure = false
        let session = try await RealServerSession.start()
        defer { session.terminate() }
        let project = try await session.createProject()
        let original = try await session.createTask(
            title: "Real server: rename me", dueDate: RealServerSession.endOfToday(), projectID: project.id,
        )
        let renamed = "Real server: renamed in the app"
        let today = session.signIn()
        today.showTodayTasks()

        let detail = today.openTask(original.title)
        detail.rename(to: renamed)
        let afterRename = try await session.waitForServer(
            "the new title to be stored",
            read: { try await session.task(id: original.id) },
            until: { $0.title == renamed },
        )
        XCTAssertFalse(afterRename.done)

        detail.completeTask()
        let afterCompletion = try await session.waitForServer(
            "the task to be marked done",
            read: { try await session.task(id: original.id) },
            until: { $0.done },
        )
        XCTAssertEqual(afterCompletion.title, renamed, "Completing the task reverted its title")

        let tasks = try await session.tasks()
        XCTAssertEqual(tasks.map(\.id), [original.id], "Editing created extra tasks on the server")
    }
}

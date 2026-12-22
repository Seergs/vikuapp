import XCTest

/// One real-server UI test's world: a fresh user on the disposable server, the
/// app under test, and helpers that wait on the server's own state rather
/// than on what the app shows. Started by `scripts/real_server.sh` (see
/// "Running real-server UI tests" in ARCHITECTURE.md); without
/// `VIKU_REAL_SERVER_URL`, `start()` skips the test.
@MainActor
final class RealServerSession {
    let server: RealServerAPI
    let account: RealServerAPI.Account
    let application: UITestApp

    private init(server: RealServerAPI, account: RealServerAPI.Account, controlled: Bool) {
        self.server = server
        self.account = account
        self.application = UITestApp(controlled: controlled)
    }

    /// `controlled` opens the app's loopback control channel, so the test can
    /// switch the device's reachability while the server stays up.
    static func start(controlled: Bool = false) async throws -> RealServerSession {
        let server = try RealServerAPI.fromEnvironment()
        return try await RealServerSession(
            server: server, account: server.registerAccount(), controlled: controlled,
        )
    }

    func control(file: StaticString = #filePath, line: UInt = #line) throws -> UITestControl {
        try XCTUnwrap(application.control, "Start the session with controlled: true", file: file, line: line)
    }

    var app: XCUIApplication {
        application.app
    }

    /// Seeds a project so tests do not depend on the server's default one.
    func createProject(title: String = "Real server project") async throws -> RealServerAPI.Project {
        try await server.createProject(title: title, as: account)
    }

    func createTask(title: String, dueDate: Date, projectID: Int) async throws -> RealServerAPI.RemoteTask {
        try await server.createTask(title: title, dueDate: dueDate, projectID: projectID, as: account)
    }

    func task(id: Int) async throws -> RealServerAPI.RemoteTask {
        try await server.task(id: id, as: account)
    }

    func tasks() async throws -> [RealServerAPI.RemoteTask] {
        try await server.tasks(as: account)
    }

    /// Edits a task directly on the server, as another device would.
    @discardableResult
    func editOnServer(taskID: Int, _ fields: [String: any Sendable]) async throws -> RealServerAPI.RemoteTask {
        try await server.updateTask(id: taskID, fields, as: account)
    }

    @discardableResult
    func signIn(file: StaticString = #filePath, line: UInt = #line) -> TodayPage {
        application.launchRealServer().connect(
            // The login session token stands in for an API token: both are
            // bearer credentials for the same user, and a test outlives
            // neither.
            name: "Real server", url: server.baseURL, token: account.token,
            file: file, line: line,
        )
    }

    func terminate() {
        application.terminate()
    }

    /// Polls the server until `condition` holds, so assertions check what was
    /// actually persisted once the app's sync has had a chance to run.
    func waitForServer<Value>(
        _ description: String,
        timeout: Duration = .seconds(20),
        read: () async throws -> Value,
        until condition: (Value) -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line,
    ) async throws -> Value {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        var value = try await read()
        while !condition(value), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(500))
            value = try await read()
        }
        if !condition(value) {
            XCTFail("Timed out waiting for the server: \(description). Last value: \(value)", file: file, line: line)
        }
        return value
    }

    /// Late enough to stay "today" whenever the suite runs, without crossing
    /// midnight.
    static func endOfToday() -> Date {
        Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: Date()) ?? Date()
    }
}

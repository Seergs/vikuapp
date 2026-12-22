import Foundation

/// Test-runner client for the opt-in loopback listener in the application.
struct UITestControl: Sendable {
    enum Operation: String, Sendable {
        case serverInfo
        case readTasks
        case createTask
        case updateTask
        case deleteTask
        case bulkUpdateTasks
        case addRelation
        case readProjects
        case createProject
        case updateProject
        case deleteProject
    }

    enum Failure: String, Sendable {
        case unavailable
        case unauthorized
    }

    struct TaskRow: Decodable, Sendable {
        let id: Int
        let title: String
        let priority: Int
        let projectID: Int
    }

    struct ProjectRow: Decodable, Sendable {
        let id: Int
        let title: String
    }

    struct Snapshot<Row: Decodable & Sendable>: Decodable, Sendable {
        let records: [Row]
        private let attempts: [String: Int]?
        private let applied: [String: Int]?

        func attempts(for operation: Operation) -> Int {
            attempts?[operation.rawValue] ?? 0
        }

        func applied(_ operation: Operation) -> Int {
            applied?[operation.rawValue] ?? 0
        }
    }

    private enum ControlError: Error {
        case invalidURL
        case invalidResponse
        case rejected(Int, String)
        case snapshotTimedOut
    }

    let port = UInt16.random(in: 49152 ... 65535)
    private let runID: UUID
    private let session: URLSession

    init(runID: UUID) {
        self.runID = runID
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 5
        self.session = URLSession(configuration: config)
    }

    func isOnline() async throws -> Bool {
        try await JSONDecoder().decode(Bool.self, from: send("/reachability"))
    }

    func setOnline(_ online: Bool) async throws {
        _ = try await send("/reachability", ["online": String(online)])
    }

    func setUnavailable(_ value: Bool, instance: Int = 0) async throws {
        _ = try await send("/unavailable", ["value": String(value), "instance": String(instance)])
    }

    func setFault(
        _ operation: Operation, delayMilliseconds: Int = 0, failure: Failure? = nil, instance: Int = 0,
    ) async throws {
        var query = ["operation": operation.rawValue, "delay": String(delayMilliseconds), "instance": String(instance)]
        query["failure"] = failure?.rawValue
        _ = try await send("/fault", query)
    }

    func removeRemoteTask(taskID: Int) async throws {
        _ = try await send("/remove-task", ["task": String(taskID)])
    }

    func editRemotePriority(taskID: Int, priority: Int, instance: Int = 0) async throws {
        _ = try await send("/edit-priority", [
            "task": String(taskID), "priority": String(priority), "instance": String(instance),
        ])
    }

    func tasks(instance: Int = 0) async throws -> Snapshot<TaskRow> {
        try await JSONDecoder().decode(Snapshot<TaskRow>.self, from: send("/tasks", ["instance": String(instance)]))
    }

    func projects(instance: Int = 0) async throws -> Snapshot<ProjectRow> {
        let data = try await send("/projects", ["instance": String(instance)])
        return try JSONDecoder().decode(Snapshot<ProjectRow>.self, from: data)
    }

    @discardableResult
    func waitForTasks(
        timeout: Duration = .seconds(15), matching condition: @Sendable (Snapshot<TaskRow>) -> Bool,
    ) async throws -> Snapshot<TaskRow> {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        repeat {
            let snapshot = try await tasks()
            if condition(snapshot) {
                return snapshot
            }
            try await clock.sleep(for: .milliseconds(100))
        } while clock.now < deadline
        throw ControlError.snapshotTimedOut
    }

    private func send(_ path: String, _ query: [String: String] = [:]) async throws -> Data {
        var endpoint = URLComponents()
        endpoint.scheme = "http"
        endpoint.host = "127.0.0.1"
        endpoint.port = Int(port)
        endpoint.path = path
        endpoint.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = endpoint.url else { throw ControlError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(runID.uuidString, forHTTPHeaderField: "X-Viku-Test-Run")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw ControlError.invalidResponse }
        guard response.statusCode == 200 else {
            throw ControlError.rejected(response.statusCode, String(bytes: data, encoding: .utf8) ?? "")
        }
        return data
    }
}

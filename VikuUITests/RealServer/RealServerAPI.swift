import Foundation
import XCTest

/// Seeds and inspects a disposable Vikunja server started by
/// `scripts/real_server.sh`. Uses API v1 endpoints only, because every
/// supported profile serves them, so fixtures look the same whichever API the
/// app picks.
///
/// The suite runs only when `VIKU_REAL_SERVER_URL` reaches the test runner
/// (`TEST_RUNNER_VIKU_REAL_SERVER_URL` through xcodebuild); otherwise each test
/// is skipped, so the regular fake-backed UI test runs are unaffected.
struct RealServerAPI {
    struct Account {
        let username: String
        let password: String
        let token: String
    }

    struct Project: Decodable {
        let id: Int
        let title: String
    }

    struct RemoteTask: Decodable {
        let id: Int
        let title: String
    }

    struct RequestError: Error, CustomStringConvertible {
        let method: String
        let path: String
        let status: Int
        let body: String

        var description: String {
            "\(method) \(path) failed with HTTP \(status): \(body)"
        }
    }

    let baseURL: URL

    static func fromEnvironment() throws -> RealServerAPI {
        let environment = ProcessInfo.processInfo.environment
        guard let value = environment["VIKU_REAL_SERVER_URL"], !value.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_VIKU_REAL_SERVER_URL to run real-server UI tests.")
        }
        guard let url = URL(string: value), url.scheme == "http" || url.scheme == "https" else {
            throw RequestError(method: "CONFIG", path: value, status: 0, body: "Invalid VIKU_REAL_SERVER_URL")
        }
        return RealServerAPI(baseURL: url)
    }

    /// Registers a fresh user with a random password, so every test gets its
    /// own isolated data on the shared disposable server.
    func registerAccount() async throws -> Account {
        let suffix = UUID().uuidString.prefix(8).lowercased()
        let username = "uitest-\(suffix)"
        let password = UUID().uuidString
        try await sendWithoutResponse(
            "POST", "register",
            body: NewUser(username: username, email: "\(username)@example.invalid", password: password),
        )
        let login: LoginToken = try await send(
            "POST", "login", body: Credentials(username: username, password: password),
        )
        return Account(username: username, password: password, token: login.token)
    }

    func createProject(title: String, as account: Account) async throws -> Project {
        try await send("PUT", "projects", body: NewProject(title: title), token: account.token)
    }

    func createTask(title: String, dueDate: Date, projectID: Int, as account: Account) async throws -> RemoteTask {
        let formatter = ISO8601DateFormatter()
        return try await send(
            "PUT", "projects/\(projectID)/tasks",
            body: NewTask(title: title, dueDate: formatter.string(from: dueDate)),
            token: account.token,
        )
    }

    private func send<Response: Decodable>(
        _ method: String, _ path: String, body: some Encodable, token: String? = nil,
    ) async throws -> Response {
        let data = try await perform(method, path, body: body, token: token)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Response.self, from: data)
    }

    private func sendWithoutResponse(
        _ method: String, _ path: String, body: some Encodable, token: String? = nil,
    ) async throws {
        _ = try await perform(method, path, body: body, token: token)
    }

    private func perform(
        _ method: String, _ path: String, body: some Encodable, token: String?,
    ) async throws -> Data {
        var request = URLRequest(url: baseURL.appending(path: "api/v1/\(path)"))
        request.httpMethod = method
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        request.httpBody = try encoder.encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200 ..< 300).contains(status) else {
            throw RequestError(
                method: method, path: path, status: status,
                body: String(bytes: data.prefix(500), encoding: .utf8) ?? "<\(data.count) bytes>",
            )
        }
        return data
    }
}

private struct NewUser: Encodable {
    let username: String
    let email: String
    let password: String
}

private struct Credentials: Encodable {
    let username: String
    let password: String
}

private struct LoginToken: Decodable {
    let token: String
}

private struct NewProject: Encodable {
    let title: String
}

private struct NewTask: Encodable {
    let title: String
    let dueDate: String
}

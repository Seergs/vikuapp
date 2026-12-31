import Foundation
import Testing
import VikunjaCore
@testable import VikunjaNetworking

/// HTTP fixtures share MockURLProtocol state, so these belong to the serialized suite.
extension URLSessionAPIClientTests {
    private static let missingScope = (
        statusCode: 401,
        body: #"{"code":11,"message":"missing, malformed, expired or otherwise invalid token provided"}"#,
    )

    private func trash(
        _ responses: [(statusCode: Int, body: String)],
    ) throws -> (VikunjaTrashRepository, RequestCapture) {
        let (session, capture) = MockURLProtocol.makeSession(responses: responses)
        let url = try #require(URL(string: "https://vikunja.example.com"))
        return (VikunjaTrashRepository(client: URLSessionAPIClient(baseURL: url, session: session)), capture)
    }

    private func trashFixture(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test
    func `trashed tasks carry their project and when and by whom they were deleted`() async throws {
        let (repository, capture) = try trash([(200, trashFixture("trashed-tasks-v2"))])

        let trashed = try #require(try await repository.fetchTrashedTasks().first)

        #expect(await capture.requests.first?.url?.path == "/api/v2/tasks/deleted")
        #expect(trashed.id == 1)
        #expect(trashed.task.title == "Buy milk")
        #expect(trashed.task.projectID == 2)
        #expect(trashed.deletedBy?.username == "tester")
        #expect(TrashRetention.expiry(deletedAt: trashed.deletedAt) > trashed.deletedAt)
    }

    @Test
    func `trashed projects list the sub-projects deleted with them`() async throws {
        let (repository, capture) = try trash([(200, trashFixture("trashed-projects-v2"))])

        let trashed = try #require(try await repository.fetchTrashedProjects().first)

        #expect(await capture.requests.first?.url?.path == "/api/v2/projects/deleted")
        #expect(trashed.project.title == "Home")
        #expect(trashed.subprojects.map(\.title) == ["Garden"])
        #expect(trashed.subprojects.first?.parentID == trashed.id)
        #expect(trashed.deletedBy?.username == "tester")
    }

    @Test
    func `restoring a task that is no longer in the trash succeeds`() async throws {
        let (repository, capture) = try trash([
            (409, #"{"title":"Conflict","status":409,"detail":"This task is not in the trash.","code":4042}"#),
        ])

        try await repository.restoreTask(id: 10)

        let request = try #require(await capture.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/v2/tasks/10/restore")
    }

    @Test
    func `restoring something inside a trashed project asks for the project first`() async throws {
        // The server answers a task with 404, like one that doesn't exist.
        let (tasks, _) = try trash([(
            404,
            #"{"title":"Not Found","status":404,"detail":"This project is in the trash.","code":3018}"#,
        )])
        await #expect(throws: VikunjaError.parentProjectInTrash) { try await tasks.restoreTask(id: 2) }

        let (projects, _) = try trash([(
            412,
            #"{"title":"Precondition Failed","status":412,"detail":"The parent project is in the trash.","code":3019}"#,
        )])
        await #expect(throws: VikunjaError.parentProjectInTrash) { try await projects.restoreProject(id: 3) }
    }

    @Test
    func `restoring something the server doesn't have reports it as missing`() async throws {
        let (repository, _) = try trash([
            (404, #"{"title":"Not Found","status":404,"detail":"This task does not exist","code":4002}"#),
        ])

        await #expect(throws: VikunjaError.notFound) { try await repository.restoreTask(id: 10) }
    }

    @Test
    func `a valid token without access to the trash isn't reported as signed out`() async throws {
        let (repository, capture) = try trash([Self.missingScope, (200, #"{"message":"ok"}"#)])

        await #expect(throws: VikunjaError.missingTokenPermission) { try await repository.restoreTask(id: 10) }
        #expect(await capture.requests.last?.url?.path == "/api/v2/token/test")
    }

    @Test
    func `an invalid token is still reported as unauthorized`() async throws {
        let (repository, _) = try trash([Self.missingScope])

        await #expect(throws: VikunjaError.unauthorized) { try await repository.fetchTrashedTasks() }
    }

    @Test(arguments: [("2.7.0", false), ("2.8.0", true), ("2.9.1", true), ("unknown", false)])
    func `supports the trash from version 2 8 0`(version: String, expected: Bool) async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"version":"\#(version)"}"#)
        let url = try #require(URL(string: "https://vikunja.example.com"))
        let provider = VikunjaCapabilityProvider(client: URLSessionAPIClient(baseURL: url, session: session))

        #expect(await provider.supports(.trash) == expected)
    }

    private actor VersionBox {
        var version: String?

        init(_ version: String?) {
            self.version = version
        }

        func save(_ version: String) {
            self.version = version
        }
    }

    @Test
    func `an unreachable server answers for the trash with its last known version`() async throws {
        let (session, _) = MockURLProtocol.makeSession(failingWith: URLError(.notConnectedToInternet))
        let url = try #require(URL(string: "https://vikunja.example.com"))
        let client = URLSessionAPIClient(baseURL: url, session: session)
        for (version, expected) in [("2.9.1", true), ("2.7.0", false), (nil, false)] {
            let provider = VikunjaCapabilityProvider(
                client: client, versionMemory: ServerVersionMemory(load: { version }, save: { _ in }),
            )
            #expect(await provider.supports(.trash) == expected)
            // Everything else still needs the server's own answer.
            #expect(await provider.supports(.apiV2) == false)
        }
    }

    @Test
    func `reading the server info remembers its version`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"version":"2.9.1"}"#)
        let url = try #require(URL(string: "https://vikunja.example.com"))
        let box = VersionBox("2.7.0")
        let provider = VikunjaCapabilityProvider(
            client: URLSessionAPIClient(baseURL: url, session: session),
            versionMemory: ServerVersionMemory(load: { await box.version }, save: { await box.save($0) }),
        )

        _ = try await provider.serverInfo()

        #expect(await box.version == "2.9.1")
    }
}

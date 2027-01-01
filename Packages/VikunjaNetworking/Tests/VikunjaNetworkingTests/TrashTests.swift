import Foundation
import Testing
import VikunjaCore
@testable import VikunjaNetworking

/// HTTP fixtures share MockURLProtocol state, so these belong to the serialized suite.
extension URLSessionAPIClientTests {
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
}

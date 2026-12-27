import Foundation
import Testing
import VikunjaCore
@testable import VikunjaNetworking

/// HTTP fixtures share MockURLProtocol state, so these belong to the serialized suite.
/// Error bodies follow the server's `pkg/models/error.go` and its v2 problem+json model.
extension URLSessionAPIClientTests {
    enum ReplayedWrite: CaseIterable {
        case addLabel
        case addRelation
        case removeRelation
        case deleteComment
        case deleteLabel
        case deleteFilter

        var alreadyApplied: ServerRejection {
            switch self {
            case .addLabel: .init(400, 8001, "This label already exists on the task.")
            case .addRelation: .init(409, 4008, "The task relation already exists.")
            case .removeRelation: .init(404, 4009, "The task relation does not exist.")
            case .deleteComment: .init(404, 4015, "This task comment does not exist")
            case .deleteLabel: .init(404, 8002, "This label does not exist.")
            case .deleteFilter: .init(404, 11001, "This saved filter does not exist.")
            }
        }

        func send(client: any APIClient, v2: Bool) async throws {
            let labels: any LabelRepositoryProtocol = v2
                ? VikunjaLabelRepositoryV2(client: client) : VikunjaLabelRepository(client: client)
            let relations: any TaskRelationRepositoryProtocol = v2
                ? VikunjaTaskRelationRepositoryV2(client: client) : VikunjaTaskRelationRepository(client: client)
            switch self {
            case .addLabel: try await labels.addLabel(3, toTask: 42)
            case .deleteLabel: try await labels.delete(id: 3)
            case .addRelation: try await relations.addRelation(kind: .subtask, otherTaskID: 43, toTask: 42)
            case .removeRelation: try await relations.removeRelation(kind: .subtask, otherTaskID: 43, fromTask: 42)
            case .deleteComment:
                let comments: any TaskCommentRepositoryProtocol = v2
                    ? VikunjaTaskCommentRepositoryV2(client: client) : VikunjaTaskCommentRepository(client: client)
                try await comments.deleteComment(7, fromTask: 42)
            case .deleteFilter:
                let filters: any FilterRepositoryProtocol = v2
                    ? VikunjaFilterRepositoryV2(client: client) : VikunjaFilterRepository(client: client)
                try await filters.deleteFilter(id: 5)
            }
        }
    }

    struct ServerRejection {
        let status: Int
        let code: Int?
        let message: String

        init(_ status: Int, _ code: Int?, _ message: String) {
            self.status = status
            self.code = code
            self.message = message
        }

        func body(v2: Bool) -> String {
            let codeField = code.map { #","code":\#($0)"# } ?? ""
            return v2
                ? #"{"title":"Error","status":\#(status),"detail":"\#(message)"\#(codeField)}"#
                : #"{"message":"\#(message)"\#(codeField)}"#
        }
    }

    private static let taskGone = ServerRejection(404, 4002, "This task does not exist")
    private static let forbidden = ServerRejection(403, nil, "Forbidden")

    private func client(_ responses: [(statusCode: Int, body: String)]) throws -> (URLSessionAPIClient, RequestCapture) {
        let (session, capture) = MockURLProtocol.makeSession(responses: responses)
        let url = try #require(URL(string: "https://vikunja.example.com"))
        return (URLSessionAPIClient(baseURL: url, session: session), capture)
    }

    @Test(arguments: ReplayedWrite.allCases, [false, true])
    func `a write whose outcome already holds succeeds`(write: ReplayedWrite, v2: Bool) async throws {
        let rejection = write.alreadyApplied
        let (client, capture) = try client([(rejection.status, rejection.body(v2: v2))])

        try await write.send(client: client, v2: v2)

        #expect(await capture.requests.count == 1)
    }

    @Test(arguments: ReplayedWrite.allCases, [false, true])
    func `a missing task or an unrecognized 404 is still a failure`(write: ReplayedWrite, v2: Bool) async throws {
        for body in [Self.taskGone.body(v2: v2), "<html>404 page not found</html>", ""] {
            let (client, _) = try client([(404, body)])
            await #expect(throws: VikunjaError.notFound) { try await write.send(client: client, v2: v2) }
        }
    }

    @Test(arguments: ReplayedWrite.allCases, [false, true])
    func `missing permission and server errors are still failures`(write: ReplayedWrite, v2: Bool) async throws {
        for rejection in [Self.forbidden, ServerRejection(500, nil, "Internal Server Error")] {
            let (client, _) = try client([(rejection.status, rejection.body(v2: v2))])
            await #expect(throws: VikunjaError.self) { try await write.send(client: client, v2: v2) }
        }
    }

    @Test(arguments: [false, true])
    func `adding a label that was deleted is still a failure`(v2: Bool) async throws {
        let rejection = ReplayedWrite.deleteLabel.alreadyApplied
        let (client, _) = try client([(rejection.status, rejection.body(v2: v2))])

        await #expect(throws: VikunjaError.notFound) { try await ReplayedWrite.addLabel.send(client: client, v2: v2) }
    }

    @Test(arguments: [false, true])
    func `removing a label already off the task succeeds after checking the task`(v2: Bool) async throws {
        for labels in ["null", "[]", #"[{"id":9,"title":"Other","hex_color":""}]"#] {
            let (client, capture) = try client([(403, Self.forbidden.body(v2: v2)), (200, taskBody(labels: labels))])

            try await labelRepository(client, v2: v2).removeLabel(3, fromTask: 42)

            let requests = await capture.requests
            #expect(requests.map(\.httpMethod) == ["DELETE", "GET"])
            #expect(requests.last?.url?.path == "/api/\(v2 ? "v2" : "v1")/tasks/42")
        }
    }

    @Test(arguments: [false, true])
    func `removing a label without permission is still a failure`(v2: Bool) async throws {
        let (client, _) = try client([
            (403, Self.forbidden.body(v2: v2)),
            (200, taskBody(labels: #"[{"id":3,"title":"Urgent","hex_color":""}]"#)),
        ])

        let error = await #expect(throws: VikunjaError.self) {
            try await labelRepository(client, v2: v2).removeLabel(3, fromTask: 42)
        }
        guard case .server(_, statusCode: 403) = error else {
            Issue.record("Expected the original rejection, got \(String(describing: error))")
            return
        }
    }

    @Test(arguments: [false, true])
    func `removing a label is a failure when the task cannot be checked`(v2: Bool) async throws {
        for status in [403, 404, 500] {
            let (client, _) = try client([(403, Self.forbidden.body(v2: v2)), (status, "")])
            await #expect(throws: VikunjaError.self) {
                try await labelRepository(client, v2: v2).removeLabel(3, fromTask: 42)
            }
        }
    }

    private func labelRepository(_ client: any APIClient, v2: Bool) -> any LabelRepositoryProtocol {
        v2 ? VikunjaLabelRepositoryV2(client: client) : VikunjaLabelRepository(client: client)
    }

    private func taskBody(labels: String) -> String {
        #"{"id":42,"title":"Buy milk","done":false,"project_id":1,"labels":\#(labels)}"#
    }
}

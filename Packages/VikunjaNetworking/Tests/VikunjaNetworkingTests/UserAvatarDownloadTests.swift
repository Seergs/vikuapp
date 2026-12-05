import Foundation
import Testing
import VikunjaCore
@testable import VikunjaNetworking

extension URLSessionAPIClientTests {
    @Test(arguments: [false, true], ["upload", "openid", "ldap"])
    func `personal avatars use the authenticated versioned endpoints`(v2: Bool, provider: String) async throws {
        let (session, capture) = MockURLProtocol.makeSession(responses: [
            (200, v2 ? #"{"version":"2.8.0"}"# : #"{"version":"2.3.0"}"#),
            (200, #"{"avatar_provider":"\#(provider)"}"#),
            (200, "avatar bytes"),
        ])
        let repository = try avatarRepository(session: session)
        let image = try await repository.fetchAvatar(username: "alex@example.com")
        let requests = await capture.requests
        let api = v2 ? "/api/v2" : "/api/v1"
        let settingsPath = v2 ? "/user/settings/avatar/provider" : "/user/settings/avatar"

        #expect(image == Data("avatar bytes".utf8))
        #expect(requests.compactMap { $0.url?.path } == [
            "/api/v1/info", api + settingsPath, api + "/avatar/alex@example.com",
        ])
        #expect(requests.last?.url?.query == "size=128")
        #expect(requests.dropFirst().allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer session" })
    }

    @Test(arguments: ["initials", "marble", "default", "gravatar", "", "unknown"])
    func `other avatar providers keep the local fallback without downloading an image`(provider: String) async throws {
        let (session, capture) = MockURLProtocol.makeSession(responses: [
            (200, #"{"version":"2.8.0"}"#),
            (200, #"{"avatar_provider":"\#(provider)"}"#),
        ])

        #expect(try await avatarRepository(session: session).fetchAvatar(username: "alex") == nil)
        #expect(await capture.requests.count == 2)
    }

    @Test
    func `failed avatar download propagates an error instead of clearing the cached image`() async throws {
        let (session, _) = MockURLProtocol.makeSession(responses: [
            (200, #"{"version":"2.8.0"}"#),
            (200, #"{"avatar_provider":"upload"}"#),
            (404, ""),
        ])
        let repository = try avatarRepository(session: session)

        await #expect(throws: VikunjaError.notFound) {
            try await repository.fetchAvatar(username: "alex")
        }
    }

    private func avatarRepository(session: URLSession) throws -> VikunjaUserAvatarRepository {
        let client = try URLSessionAPIClient(
            baseURL: #require(URL(string: "https://vikunja.example.com")),
            session: session,
            authTokenProvider: { "session" },
        )
        return VikunjaUserAvatarRepository(
            client: client, capabilityProvider: VikunjaCapabilityProvider(client: client),
        )
    }
}

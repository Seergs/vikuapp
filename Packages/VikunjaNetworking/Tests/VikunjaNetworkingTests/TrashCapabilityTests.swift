import Foundation
import Testing
import VikunjaCore
@testable import VikunjaNetworking

/// HTTP fixtures share MockURLProtocol state, so these belong to the serialized suite.
extension URLSessionAPIClientTests {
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

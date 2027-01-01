import Foundation
import Testing
import VikunjaCore
@testable import VikunjaNetworking

/// MockURLProtocol uses static state shared across requests, so this suite runs
/// serialized to avoid clobbering itself with tests running in parallel.
@Suite(.serialized)
struct URLSessionAPIClientTests {
    @Test
    func `decodes successful response`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"version":"0.24.6"}"#)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        let info: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())

        #expect(info.version == "0.24.6")
    }

    @Test
    func `maps unauthorized status to domain error`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 401, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        await #expect(throws: VikunjaError.unauthorized) {
            let _: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())
        }
    }

    @Test(arguments: [
        ("/api/v1/login", "login-wrong-credentials", "application/json", 403),
        ("/api/v1/login", "login-wrong-credentials", "application/json", 412),
        ("/api/v2/login", "login-wrong-credentials-v2", "application/problem+json", 403),
    ])
    func `maps Vikunja error 1011 to rejected password credentials`(
        path: String, fixtureName: String, contentType: String, statusCode: Int,
    ) async throws {
        let body = try Self.fixture(fixtureName)
        let (session, _) = MockURLProtocol.makeSession(
            statusCode: statusCode, body: body, headers: ["Content-Type": contentType],
        )
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        await #expect(throws: VikunjaError.unauthorized) {
            let _: AuthTokenDTO = try await client.send(Endpoint(path: path, method: .post))
        }
    }

    @Test(arguments: [
        ("/api/v1/login", "login-unconfirmed-email", "application/json", VikunjaError.emailConfirmationRequired),
        ("/api/v2/login", "login-disabled-account-v2", "application/problem+json", VikunjaError.accountDisabled),
    ])
    func `account preconditions do not start a two-factor challenge`(
        path: String, fixtureName: String, contentType: String, expectedError: VikunjaError,
    ) async throws {
        let body = try Self.fixture(fixtureName)
        let (session, _) = MockURLProtocol.makeSession(
            statusCode: 412, body: body, headers: ["Content-Type": contentType],
        )
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        await #expect(throws: expectedError) {
            let _: AuthTokenDTO = try await client.send(Endpoint(path: path, method: .post))
        }
    }

    @Test
    func `maps A timed out url error to domain timeout error`() async throws {
        let (session, _) = MockURLProtocol.makeSession(failingWith: URLError(.timedOut))
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        await #expect(throws: VikunjaError.timeout) {
            let _: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())
        }
    }

    @Test
    func `maps no internet connection to the distinct offline state`() async throws {
        let (session, _) = MockURLProtocol.makeSession(failingWith: URLError(.notConnectedToInternet))
        let client = try URLSessionAPIClient(
            baseURL: #require(URL(string: "https://vikunja.example.com")),
            session: session,
        )
        await #expect(throws: VikunjaError.offline) {
            let _: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())
        }
    }

    @Test
    func `maps A non timeout url error to domain network error`() async throws {
        let (session, _) = MockURLProtocol.makeSession(failingWith: URLError(.cannotFindHost))
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        do {
            let _: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())
            Issue.record("Expected VikunjaError.network to be thrown")
        } catch VikunjaError.network {
            // Expected.
        }
    }

    @Test
    func `maps A v2 problem plus json error to A readable server message`() async throws {
        let body = #"""
        {"title":"Validation failed","status":422,"detail":"Title cannot be empty","code":4017}
        """#
        let (session, _) = MockURLProtocol.makeSession(
            statusCode: 422,
            body: body,
            headers: ["Content-Type": "application/problem+json"],
        )
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        await #expect(throws: VikunjaError.server(
            message: "Validation failed: Title cannot be empty (4017)",
            statusCode: 422,
        )) {
            let _: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())
        }
    }

    @Test
    func `falls back to raw body text when the content type is not problem plus json`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 500, body: "internal server error")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        await #expect(throws: VikunjaError.server(message: "internal server error", statusCode: 500)) {
            let _: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())
        }
    }

    @Test
    func `falls back to raw body text when A problem plus json body fails to decode`() async throws {
        let (session, _) = MockURLProtocol.makeSession(
            statusCode: 500,
            body: "not json",
            headers: ["Content-Type": "application/problem+json"],
        )
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        await #expect(throws: VikunjaError.server(message: "not json", statusCode: 500)) {
            let _: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())
        }
    }

    @Test(arguments: ["application/problem+json", "application/json"])
    func `bucket capacity uses its structured code instead of matching error text`(contentType: String) async throws {
        let (session, _) = try MockURLProtocol.makeSession(
            statusCode: 412, body: Self.fixture("bucket-limit-exceeded"),
            headers: ["Content-Type": contentType],
        )
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        await #expect(throws: VikunjaError.bucketFull) {
            let _: TaskDTO = try await client.send(VikunjaEndpoints.info())
        }
    }

    @Test func `another precondition code retains the generic server failure`() async throws {
        let body = try Self.fixture("bucket-limit-exceeded").replacingOccurrences(of: "10004", with: "10003")
        let (session, _) = MockURLProtocol.makeSession(
            statusCode: 412, body: body, headers: ["Content-Type": "application/problem+json"],
        )
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        do {
            let _: TaskDTO = try await client.send(VikunjaEndpoints.info())
            Issue.record("Expected precondition failure")
        } catch let VikunjaError.server(message, statusCode) {
            #expect(statusCode == 412)
            #expect(message.hasSuffix("(10003)"))
        }
    }

    @Test
    func `attaches bearer token from provider`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"version":"0.24.6"}"#)
        let client = try URLSessionAPIClient(
            baseURL: #require(URL(string: "https://vikunja.example.com")),
            session: session,
            authTokenProvider: { "test-token" },
        )

        let _: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())

        #expect(await capture.lastRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
    }

    // `VikunjaCapabilityProvider.supports(.apiV2)` is tested here for the
    // same reason as `VikunjaLabelRepository` below — it shares
    // `MockURLProtocol`'s static state with this `.serialized` suite.

    @Test
    func `supports apiV2 when the server version is at the minimum`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"version":"2.4.0"}"#)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let provider = VikunjaCapabilityProvider(client: client)

        #expect(await provider.supports(.apiV2) == true)
    }

    @Test
    func `supports apiV2 when the server version is above the minimum`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"version":"3.1.0"}"#)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let provider = VikunjaCapabilityProvider(client: client)

        #expect(await provider.supports(.apiV2) == true)
    }

    @Test
    func `does not support apiV2 when the server version is below the minimum`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"version":"2.3.9"}"#)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let provider = VikunjaCapabilityProvider(client: client)

        #expect(await provider.supports(.apiV2) == false)
    }

    @Test
    func `does not support apiV2 when the server version is unparseable`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"version":"unknown"}"#)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let provider = VikunjaCapabilityProvider(client: client)

        #expect(await provider.supports(.apiV2) == false)
    }

    @Test(arguments: [("v2.3.0", true), ("2.9.1", true), ("2.2.9", false), ("0.24.6", false), ("unknown", false)])
    func `supports the oauth server from version 2 3 0`(version: String, expected: Bool) async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"version":"\#(version)"}"#)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let provider = VikunjaCapabilityProvider(client: client)

        #expect(await provider.supports(.oauthServer) == expected)
    }

    @Test
    func `serverInfo falls back to v2 info when v1 info 404s`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(responses: [
            (404, ""),
            (200, #"{"version":"4.0.0","caldav_enabled":true,"totp_enabled":true,"max_file_size":"20MB"}"#),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let provider = VikunjaCapabilityProvider(client: client)

        let info = try await provider.serverInfo()

        #expect(info.version == "4.0.0")
        #expect(info.caldavEnabled == true)
        let requests = await capture.requests
        #expect(requests.count == 2)
        #expect(requests[0].url?.path == "/api/v1/info")
        #expect(requests[1].url?.path == "/api/v2/info")
    }

    @Test
    func `serverInfo never falls back to v2 info once v1 info succeeds`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"version":"0.24.6"}"#)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let provider = VikunjaCapabilityProvider(client: client)

        _ = try await provider.serverInfo()

        let requests = await capture.requests
        #expect(requests.count == 1)
        #expect(requests[0].url?.path == "/api/v1/info")
    }

    @Test
    func `serverInfo does not fall back to v2 info on A non 404 failure`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 500, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let provider = VikunjaCapabilityProvider(client: client)

        await #expect(throws: VikunjaError.self) {
            _ = try await provider.serverInfo()
        }
    }

    @Test
    func `probeServerInfo fetches fresh info without replacing the cached server info`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(responses: [
            (200, #"{"version":"2.4.0"}"#),
            (404, ""),
            (200, #"{"version":"4.0.0"}"#),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let provider = VikunjaCapabilityProvider(client: client)

        #expect(try await provider.serverInfo().version == "2.4.0")
        #expect(try await provider.probeServerInfo().version == "4.0.0")
        #expect(try await provider.serverInfo().version == "2.4.0")
        let paths = await capture.requests.map { $0.url?.path }
        #expect(paths == ["/api/v1/info", "/api/v1/info", "/api/v2/info"])
    }

    @Test(arguments: [("2.2.9", false), ("2.3.0", true)])
    func `capabilities of already probed info need no request`(version: String, supportsOAuth: Bool) async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 500, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let provider = VikunjaCapabilityProvider(client: client)
        let info = VikunjaServerInfo(
            version: version,
            caldavEnabled: false,
            totpEnabled: false,
            registrationEnabled: false,
        )

        #expect(await provider.supports(.oauthServer, in: info) == supportsOAuth)
        #expect(await capture.requests.isEmpty)
    }

    @Test
    func `serverInfo single flights concurrent first callers`() async throws {
        // Reproduces AccountTaskLoader firing one apiV2 check per project,
        // all at once via withTaskGroup, before any of them sees the cache
        // populated.
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"version":"2.4.0"}"#)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let provider = VikunjaCapabilityProvider(client: client)

        async let first = provider.serverInfo()
        async let second = provider.serverInfo()
        async let third = provider.serverInfo()
        let results = try await [first, second, third]

        #expect(results.allSatisfy { $0.version == "2.4.0" })
        #expect(await capture.requests.count == 1)
    }

    // `VikunjaTaskRepository.update(_:)`'s safe-update behavior is tested
    // here rather than in its own suite: it's driven by the same
    // `MockURLProtocol` shared static state, and `.serialized` only
    // serializes tests *within* one suite — a second suite touching that
    // state runs concurrently with this one by default and corrupts it.
    @Test
    func `update fetches the current task first then sends A merged body`() async throws {
        let getResponse = #"""
        {
          "id": 1, "title": "Buy coffee", "description": "Whole beans", "done": false,
          "due_date": "2026-08-30T00:00:00Z", "priority": 3, "project_id": 4,
          "percent_done": 0.5, "hex_color": "00ff00", "is_favorite": true,
          "repeat_after": 604800, "repeat_mode": 1, "cover_image_attachment_id": 42
        }
        """#
        // Simulates Vikunja's real behavior: the update response doesn't
        // echo every field back (no percent_done/hex_color/... here) — that
        // asymmetry is exactly why `update(_:)` must merge onto a prior GET
        // rather than trust this response to carry everything.
        let postResponse = #"""
        {
          "id": 1, "title": "Buy coffee", "description": "Whole beans", "done": true,
          "due_date": "2026-08-30T00:00:00Z", "priority": 3, "project_id": 4
        }
        """#
        let (session, capture) = MockURLProtocol.makeSession(responses: [
            (200, getResponse),
            (200, postResponse),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskRepository(client: client)

        let updated = try await repository.update(
            VikunjaTask(
                id: 1,
                title: "Buy coffee",
                description: "Whole beans",
                isDone: true,
                priority: .high,
                projectID: 4,
            ),
        )

        #expect(updated.isDone == true)

        let requests = await capture.requests
        #expect(requests.count == 2)
        #expect(requests[0].httpMethod == "GET")
        #expect(requests[0].url?.path == "/api/v1/tasks/1")
        #expect(requests[1].httpMethod == "POST")
        #expect(requests[1].url?.path == "/api/v1/tasks/1")

        let sentBody = try #require(requests[1].httpBody)
        let sentJSON = try #require(JSONSerialization.jsonObject(with: sentBody) as? [String: Any])
        #expect(sentJSON["done"] as? Bool == true)
        #expect(sentJSON["percent_done"] as? Double == 0.5)
        #expect(sentJSON["hex_color"] as? String == "00ff00")
        #expect(sentJSON["is_favorite"] as? Bool == true)
        #expect(sentJSON["repeat_after"] as? Int == 604_800)
        #expect(sentJSON["repeat_mode"] as? Int == 1)
        #expect(sentJSON["cover_image_attachment_id"] as? Int == 42)
    }

    @Test(arguments: [false, true])
    func `magic updates only its nested preference with the correct API contract`(v2: Bool) async throws {
        let url = try #require(Bundle.module.url(forResource: "user-quick-add-settings", withExtension: "json"))
        let original = try Data(contentsOf: url)
        var refreshed = try #require(JSONSerialization.jsonObject(with: original) as? [String: Any])
        var refreshedSettings = try #require(refreshed["settings"] as? [String: Any])
        var frontend = try #require(refreshedSettings["frontend_settings"] as? [String: Any])
        frontend["quick_add_magic_mode"] = "disabled"
        refreshedSettings["frontend_settings"] = frontend
        refreshed["settings"] = refreshedSettings
        let refreshedData = try JSONSerialization.data(withJSONObject: refreshed)
        let refreshedBody = try #require(String(data: refreshedData, encoding: .utf8))
        let (session, capture) = try MockURLProtocol.makeSession(responses: [
            (200, #require(String(data: original, encoding: .utf8))),
            (200, #"{"message":"ok"}"#),
            (200, refreshedBody),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository: UserRepositoryProtocol = v2
            ? VikunjaUserRepositoryV2(client: client) : VikunjaUserRepository(client: client)
        let user = try await repository.updateQuickAddMagicMode(.disabled)
        #expect(user.quickAddMagicMode == .disabled)
        let requests = await capture.requests
        #expect(requests.count == 3)
        let prefix = v2 ? "/api/v2" : "/api/v1"
        let expectedPaths = [prefix + "/user", prefix + "/user/settings/general", prefix + "/user"]
        #expect(requests.map { $0.url?.path } == expectedPaths)
        #expect(requests.map(\.httpMethod) == ["GET", v2 ? "PUT" : "POST", "GET"])
        let sent = try #require(requests[1].httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: sent) as? [String: Any])
        // extra_settings_links is server-provided and intentionally not written.
        refreshedSettings.removeValue(forKey: "extra_settings_links")
        let expectedData = try JSONSerialization.data(withJSONObject: refreshedSettings, options: .sortedKeys)
        let actualData = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        #expect(actualData == expectedData)
    }

    @Test(arguments: [false, true])
    func `missing account settings never triggers a destructive Magic update`(v2: Bool) async throws {
        let url = try #require(Bundle.module.url(forResource: "user", withExtension: "json"))
        var original = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        original.removeValue(forKey: "settings")
        let body = try #require(String(data: JSONSerialization.data(withJSONObject: original), encoding: .utf8))
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: body)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository: UserRepositoryProtocol = v2
            ? VikunjaUserRepositoryV2(client: client) : VikunjaUserRepository(client: client)
        await #expect(throws: VikunjaError.decoding("Current user settings are missing")) {
            try await repository.updateQuickAddMagicMode(.todoist)
        }
        #expect(await capture.requests.count == 1)
    }

    // `VikunjaUserRepository.updateDefaultProject(id:)`'s read-modify-write
    // behavior is tested here for the same reason as
    // `VikunjaTaskRepository.update(_:)` above.
    @Test
    func `update default project fetches the current user merges only the project then refetches`() async throws {
        let getResponse = #"""
        {
          "id": 3, "name": "QA User", "username": "qa-user",
          "settings": {
            "name": "QA User", "email_reminders_enabled": false, "discoverable_by_name": false,
            "discoverable_by_email": false, "overdue_tasks_reminders_enabled": true,
            "overdue_tasks_reminders_time": "9:00", "default_project_id": 6, "week_start": 0,
            "language": "en", "timezone": "UTC", "frontend_settings": null
          }
        }
        """#
        // Simulates the real write endpoint's full-object-replace contract:
        // the POST response shape isn't part of this app's verified
        // contract, so the repository discards it and refetches instead.
        let postResponse = #"{"message": "ok"}"#
        let refetchResponse = #"""
        {
          "id": 3, "name": "QA User", "username": "qa-user",
          "settings": {
            "name": "QA User", "email_reminders_enabled": false, "discoverable_by_name": false,
            "discoverable_by_email": false, "overdue_tasks_reminders_enabled": true,
            "overdue_tasks_reminders_time": "9:00", "default_project_id": 9, "week_start": 0,
            "language": "en", "timezone": "UTC", "frontend_settings": null
          }
        }
        """#
        let (session, capture) = MockURLProtocol.makeSession(responses: [
            (200, getResponse),
            (200, postResponse),
            (200, refetchResponse),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaUserRepository(client: client)

        let updated = try await repository.updateDefaultProject(id: 9)

        #expect(updated.defaultProjectID == 9)

        let requests = await capture.requests
        #expect(requests.count == 3)
        #expect(requests[0].httpMethod == "GET")
        #expect(requests[0].url?.path == "/api/v1/user")
        #expect(requests[1].httpMethod == "POST")
        #expect(requests[1].url?.path == "/api/v1/user/settings/general")
        #expect(requests[2].httpMethod == "GET")
        #expect(requests[2].url?.path == "/api/v1/user")

        // The write must carry every other settings field forward unchanged
        // (full-object replace) with only `default_project_id` updated.
        let sentBody = try #require(requests[1].httpBody)
        let sentJSON = try #require(JSONSerialization.jsonObject(with: sentBody) as? [String: Any])
        #expect(sentJSON["default_project_id"] as? Int == 9)
        #expect(sentJSON["name"] as? String == "QA User")
        #expect(sentJSON["email_reminders_enabled"] as? Bool == false)
        #expect(sentJSON["overdue_tasks_reminders_enabled"] as? Bool == true)
        #expect(sentJSON["overdue_tasks_reminders_time"] as? String == "9:00")
        #expect(sentJSON["timezone"] as? String == "UTC")
        #expect(sentJSON["language"] as? String == "en")
    }

    // `VikunjaUserRepository.updateOverdueTasksRemindersTime(_:)`'s
    // read-modify-write behavior is tested here for the same reason as
    // `updateDefaultProject(id:)` above.
    @Test
    func `update overdue tasks reminders time fetches the current user merges only the time then refetches`() async throws {
        let getResponse = #"""
        {
          "id": 3, "name": "QA User", "username": "qa-user",
          "settings": {
            "name": "QA User", "email_reminders_enabled": false, "discoverable_by_name": false,
            "discoverable_by_email": false, "overdue_tasks_reminders_enabled": true,
            "overdue_tasks_reminders_time": "9:00", "default_project_id": 6, "week_start": 0,
            "language": "en", "timezone": "UTC", "frontend_settings": null
          }
        }
        """#
        let postResponse = #"{"message": "ok"}"#
        let refetchResponse = #"""
        {
          "id": 3, "name": "QA User", "username": "qa-user",
          "settings": {
            "name": "QA User", "email_reminders_enabled": false, "discoverable_by_name": false,
            "discoverable_by_email": false, "overdue_tasks_reminders_enabled": true,
            "overdue_tasks_reminders_time": "14:30", "default_project_id": 6, "week_start": 0,
            "language": "en", "timezone": "UTC", "frontend_settings": null
          }
        }
        """#
        let (session, capture) = MockURLProtocol.makeSession(responses: [
            (200, getResponse),
            (200, postResponse),
            (200, refetchResponse),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaUserRepository(client: client)

        let updated = try await repository.updateOverdueTasksRemindersTime("14:30")

        #expect(updated.overdueTasksRemindersTime == "14:30")

        let requests = await capture.requests
        #expect(requests.count == 3)
        #expect(requests[0].httpMethod == "GET")
        #expect(requests[0].url?.path == "/api/v1/user")
        #expect(requests[1].httpMethod == "POST")
        #expect(requests[1].url?.path == "/api/v1/user/settings/general")
        #expect(requests[2].httpMethod == "GET")
        #expect(requests[2].url?.path == "/api/v1/user")

        // The write must carry every other settings field forward unchanged
        // (full-object replace) with only `overdue_tasks_reminders_time` updated.
        let sentBody = try #require(requests[1].httpBody)
        let sentJSON = try #require(JSONSerialization.jsonObject(with: sentBody) as? [String: Any])
        #expect(sentJSON["overdue_tasks_reminders_time"] as? String == "14:30")
        #expect(sentJSON["default_project_id"] as? Int == 6)
        #expect(sentJSON["name"] as? String == "QA User")
        #expect(sentJSON["overdue_tasks_reminders_enabled"] as? Bool == true)
        #expect(sentJSON["timezone"] as? String == "UTC")
        #expect(sentJSON["language"] as? String == "en")
    }

    // `VikunjaTaskRepositoryV2` and the v1/v2 parity for
    // `TaskRepositoryProtocol` are tested here for the same reason as
    // `VikunjaTaskRepository.update(_:)` above.

    private static let taskV2Body = #"""
    {"id": 1, "title": "Buy coffee", "description": "Whole beans", "done": false,
     "due_date": "2026-08-30T00:00:00Z", "priority": 3, "project_id": 4}
    """#

    @Test
    func `fetch tasks v2 unwraps the envelope`() async throws {
        let body = "{\"items\": [" + Self.taskV2Body
            + "], \"total\": 1, \"page\": 1, \"per_page\": 50, \"total_pages\": 1}"
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: body)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskRepositoryV2(client: client)

        let tasks = try await repository.fetchTasks(projectID: 4)

        #expect(tasks.map(\.title) == ["Buy coffee"])
        let request = try #require(await capture.lastRequest)
        #expect(request.url?.path == "/api/v2/projects/4/tasks")
    }

    @Test
    func `fetch tasks v2 reads every page in the envelope`() async throws {
        let firstPage = "{\"items\": [" + Self.taskV2Body
            + "], \"total\": 2, \"page\": 1, \"per_page\": 1, \"total_pages\": 2}"
        let secondTask = #"""
        {"id": 2, "title": "Page two", "description": "", "done": false,
         "due_date": "2026-08-30T00:00:00Z", "priority": 3, "project_id": 4}
        """#
        let secondPage = "{\"items\": [" + secondTask
            + "], \"total\": 2, \"page\": 2, \"per_page\": 1, \"total_pages\": 2}"
        let (session, capture) = MockURLProtocol.makeSession(responses: [
            (200, firstPage),
            (200, secondPage),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskRepositoryV2(client: client)

        let tasks = try await repository.fetchTasks(projectID: -8)

        #expect(tasks.map(\.title) == ["Buy coffee", "Page two"])
        let requests = await capture.requests
        #expect(requests.count == 2)
        #expect(requests[0].url?.query == "page=1")
        #expect(try URLComponents(url: #require(requests[1].url), resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "page" })?.value == "2")
    }

    @Test
    func `fetch tasks v1 reads every page from pagination headers`() async throws {
        let responseBody = "[" + Self.taskV2Body + "]"
        let (session, capture) = MockURLProtocol.makeSession(responses: [
            MockURLProtocol.ScriptedResponse(
                statusCode: 200,
                body: responseBody,
                headers: ["x-pagination-total-pages": "2"],
            ),
            MockURLProtocol.ScriptedResponse(statusCode: 200, body: responseBody),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskRepository(client: client)

        let tasks = try await repository.fetchTasks(projectID: -8)

        #expect(tasks.count == 2)
        let requests = await capture.requests
        #expect(requests.count == 2)
        #expect(requests[0].url?.query == "page=1")
        #expect(try URLComponents(url: #require(requests[1].url), resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "page" })?.value == "2")
    }

    @Test
    func `create task v2 PO STs to the project tasks endpoint AND reads back the 201 response`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 201, body: Self.taskV2Body)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskRepositoryV2(client: client)

        let created = try await repository.create(VikunjaTask(id: 0, title: "Buy coffee", projectID: 4))

        #expect(created.id == 1)
        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/v2/projects/4/tasks")
    }

    @Test
    func `update task v2 fetches the current task first then PU ts A merged body`() async throws {
        let getResponse = #"""
        {
          "id": 1, "title": "Buy coffee", "description": "Whole beans", "done": false,
          "due_date": "2026-08-30T00:00:00Z", "priority": 3, "project_id": 4,
          "percent_done": 0.5, "hex_color": "00ff00", "is_favorite": true,
          "repeat_after": 604800, "repeat_mode": 1, "cover_image_attachment_id": 42
        }
        """#
        let putResponse = #"""
        {
          "id": 1, "title": "Buy coffee", "description": "Whole beans", "done": true,
          "due_date": "2026-08-30T00:00:00Z", "priority": 3, "project_id": 4
        }
        """#
        let (session, capture) = MockURLProtocol.makeSession(responses: [
            (200, getResponse),
            (200, putResponse),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskRepositoryV2(client: client)

        let updated = try await repository.update(
            VikunjaTask(
                id: 1, title: "Buy coffee", description: "Whole beans",
                isDone: true, priority: .high, projectID: 4,
            ),
        )

        #expect(updated.isDone == true)

        let requests = await capture.requests
        #expect(requests.count == 2)
        #expect(requests[0].httpMethod == "GET")
        #expect(requests[0].url?.path == "/api/v2/tasks/1")
        #expect(requests[1].httpMethod == "PUT")
        #expect(requests[1].url?.path == "/api/v2/tasks/1")

        let sentBody = try #require(requests[1].httpBody)
        let sentJSON = try #require(JSONSerialization.jsonObject(with: sentBody) as? [String: Any])
        #expect(sentJSON["percent_done"] as? Double == 0.5)
        #expect(sentJSON["hex_color"] as? String == "00ff00")
        #expect(sentJSON["repeat_after"] as? Int == 604_800)
    }

    @Test
    func `delete task v2 DELET es with an empty 204 response`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 204, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskRepositoryV2(client: client)

        try await repository.delete(id: 1)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v2/tasks/1")
    }

    @Test
    func `search tasks v2 uses the q query parameter AND unwraps the envelope`() async throws {
        let body = "{\"items\": [" + Self.taskV2Body
            + "], \"total\": 1, \"page\": 1, \"per_page\": 50, \"total_pages\": 1}"
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: body)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskRepositoryV2(client: client)

        let tasks = try await repository.searchTasks(query: "coffee")

        #expect(tasks.map(\.title) == ["Buy coffee"])
        let request = try #require(await capture.lastRequest)
        #expect(request.url?.path == "/api/v2/tasks")
        #expect(request.url?.query == "q=coffee&page=1")
    }

    @Test
    func `create task returns the same domain result across v1 AND v2 despite different status codes`() async throws {
        let cases = [
            (200, "/api/v1/projects/4/tasks", "PUT"),
            (201, "/api/v2/projects/4/tasks", "POST"),
        ]
        for (statusCode, path, method) in cases {
            let (session, capture) = MockURLProtocol.makeSession(statusCode: statusCode, body: Self.taskV2Body)
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: TaskRepositoryProtocol = method == "PUT"
                ? VikunjaTaskRepository(client: client)
                : VikunjaTaskRepositoryV2(client: client)

            let created = try await repository.create(VikunjaTask(id: 0, title: "Buy coffee", projectID: 4))

            #expect(created.title == "Buy coffee")
            let request = try #require(await capture.lastRequest)
            #expect(request.httpMethod == method)
            #expect(request.url?.path == path)
        }
    }

    @Test
    func `delete task succeeds across v1 AND v2 despite different response bodies`() async throws {
        for (statusCode, path) in [(200, "/api/v1/tasks/1"), (204, "/api/v2/tasks/1")] {
            let (session, _) = MockURLProtocol.makeSession(statusCode: statusCode, body: "")
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: TaskRepositoryProtocol = path.contains("v1")
                ? VikunjaTaskRepository(client: client)
                : VikunjaTaskRepositoryV2(client: client)

            try await repository.delete(id: 1)
        }
    }

    // `VikunjaLabelRepository` is tested here rather than in its own suite
    // for the same reason as `VikunjaTaskRepository.update(_:)` above: it
    // shares `MockURLProtocol`'s static state with this suite, and only
    // tests *within* one `.serialized` suite are guaranteed not to run
    // concurrently with each other.

    @Test
    func `fetch labels decodes the label list`() async throws {
        let (session, _) = MockURLProtocol.makeSession(
            statusCode: 200,
            body: #"[{"id":10,"title":"home","hex_color":"ff00ff"}]"#,
        )
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaLabelRepository(client: client)

        let labels = try await repository.fetchLabels()

        #expect(labels == [Label(id: 10, title: "home", hexColor: "ff00ff")])
    }

    @Test
    func `create label PU ts to the labels endpoint`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(
            statusCode: 200,
            body: #"{"id":11,"title":"work","hex_color":"00ff00"}"#,
        )
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaLabelRepository(client: client)

        let created = try await repository.create(Label(id: 0, title: "work", hexColor: "00ff00"))

        #expect(created == Label(id: 11, title: "work", hexColor: "00ff00"))
        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path == "/api/v1/labels")
    }

    @Test
    func `delete label DELET es the label by ID`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaLabelRepository(client: client)

        try await repository.delete(id: 11)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v1/labels/11")
    }

    @Test
    func `add label PU ts the label ID onto the tasks labels endpoint`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaLabelRepository(client: client)

        try await repository.addLabel(10, toTask: 1)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path == "/api/v1/tasks/1/labels")
        let sentBody = try #require(request.httpBody)
        let sentJSON = try #require(JSONSerialization.jsonObject(with: sentBody) as? [String: Any])
        #expect(sentJSON["label_id"] as? Int == 10)
    }

    @Test
    func `remove label DELET es the label from the task`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaLabelRepository(client: client)

        try await repository.removeLabel(10, fromTask: 1)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v1/tasks/1/labels/10")
    }

    // `VikunjaLabelRepositoryV2` and the v1/v2 parity for
    // `LabelRepositoryProtocol` are tested here for the same reason as
    // `VikunjaLabelRepository` above.

    @Test
    func `fetch labels v2 unwraps the envelope`() async throws {
        let body = #"""
        {"items": [{"id":10,"title":"home","hex_color":"ff00ff"}],
         "total": 1, "page": 1, "per_page": 50, "total_pages": 1}
        """#
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: body)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaLabelRepositoryV2(client: client)

        let labels = try await repository.fetchLabels()

        #expect(labels == [Label(id: 10, title: "home", hexColor: "ff00ff")])
        let request = try #require(await capture.lastRequest)
        #expect(request.url?.path == "/api/v2/labels")
    }

    @Test
    func `create label v2 PO STs AND reads back the 201 response`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(
            statusCode: 201,
            body: #"{"id":11,"title":"work","hex_color":"00ff00"}"#,
        )
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaLabelRepositoryV2(client: client)

        let created = try await repository.create(Label(id: 0, title: "work", hexColor: "00ff00"))

        #expect(created == Label(id: 11, title: "work", hexColor: "00ff00"))
        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/v2/labels")
    }

    @Test
    func `delete label v2 DELET es with an empty 204 response`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 204, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaLabelRepositoryV2(client: client)

        try await repository.delete(id: 11)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v2/labels/11")
    }

    @Test
    func `add label v2 PO STs the label ID onto the tasks labels endpoint`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 201, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaLabelRepositoryV2(client: client)

        try await repository.addLabel(10, toTask: 1)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/v2/tasks/1/labels")
        let sentBody = try #require(request.httpBody)
        let sentJSON = try #require(JSONSerialization.jsonObject(with: sentBody) as? [String: Any])
        #expect(sentJSON["label_id"] as? Int == 10)
    }

    @Test
    func `remove label v2 DELET es with an empty 204 response`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 204, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaLabelRepositoryV2(client: client)

        try await repository.removeLabel(10, fromTask: 1)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v2/tasks/1/labels/10")
    }

    @Test
    func `create label returns the same domain result across v1 AND v2 despite different status codes`() async throws {
        let cases = [
            (200, "/api/v1/labels", "PUT"),
            (201, "/api/v2/labels", "POST"),
        ]
        for (statusCode, path, method) in cases {
            let body = #"{"id":11,"title":"work","hex_color":"00ff00"}"#
            let (session, capture) = MockURLProtocol.makeSession(statusCode: statusCode, body: body)
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: LabelRepositoryProtocol = method == "PUT"
                ? VikunjaLabelRepository(client: client)
                : VikunjaLabelRepositoryV2(client: client)

            let created = try await repository.create(Label(id: 0, title: "work", hexColor: "00ff00"))

            #expect(created == Label(id: 11, title: "work", hexColor: "00ff00"))
            let request = try #require(await capture.lastRequest)
            #expect(request.httpMethod == method)
            #expect(request.url?.path == path)
        }
    }

    @Test
    func `delete label succeeds across v1 AND v2 despite different response bodies`() async throws {
        for (statusCode, path) in [(200, "/api/v1/labels/11"), (204, "/api/v2/labels/11")] {
            let (session, _) = MockURLProtocol.makeSession(statusCode: statusCode, body: "")
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: LabelRepositoryProtocol = path.contains("v1")
                ? VikunjaLabelRepository(client: client)
                : VikunjaLabelRepositoryV2(client: client)

            try await repository.delete(id: 11)
        }
    }

    // `VikunjaTaskRelationRepository` is tested here for the same reason as
    // `VikunjaLabelRepository` above.

    @Test
    func `add relation PU ts the relation kind and other task ID onto the tasks relations endpoint`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskRelationRepository(client: client)

        try await repository.addRelation(kind: .subtask, otherTaskID: 2, toTask: 1)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path == "/api/v1/tasks/1/relations")
        let sentBody = try #require(request.httpBody)
        let sentJSON = try #require(JSONSerialization.jsonObject(with: sentBody) as? [String: Any])
        #expect(sentJSON["relation_kind"] as? String == "subtask")
        #expect(sentJSON["other_task_id"] as? Int == 2)
    }

    @Test
    func `remove relation DELET es the relation by kind and other task ID`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskRelationRepository(client: client)

        try await repository.removeRelation(kind: .blocked, otherTaskID: 3, fromTask: 1)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v1/tasks/1/relations/blocked/3")
    }

    // `VikunjaTaskRelationRepositoryV2` and the v1/v2 parity for
    // `TaskRelationRepositoryProtocol` are tested here for the same reason
    // as `VikunjaLabelRepository` above.

    @Test
    func `add relation v2 PO STs the relation kind and other task ID AND reads the 201 response`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 201, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskRelationRepositoryV2(client: client)

        try await repository.addRelation(kind: .subtask, otherTaskID: 2, toTask: 1)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/v2/tasks/1/relations")
        let sentBody = try #require(request.httpBody)
        let sentJSON = try #require(JSONSerialization.jsonObject(with: sentBody) as? [String: Any])
        #expect(sentJSON["relation_kind"] as? String == "subtask")
        #expect(sentJSON["other_task_id"] as? Int == 2)
    }

    @Test
    func `remove relation v2 DELET es with an empty 204 response`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 204, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskRelationRepositoryV2(client: client)

        try await repository.removeRelation(kind: .blocked, otherTaskID: 3, fromTask: 1)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v2/tasks/1/relations/blocked/3")
    }

    @Test
    func `add relation succeeds across v1 AND v2 despite different status codes`() async throws {
        let cases = [
            (200, "/api/v1/tasks/1/relations", "PUT"),
            (201, "/api/v2/tasks/1/relations", "POST"),
        ]
        for (statusCode, path, method) in cases {
            let (session, capture) = MockURLProtocol.makeSession(statusCode: statusCode, body: "")
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: TaskRelationRepositoryProtocol = method == "PUT"
                ? VikunjaTaskRelationRepository(client: client)
                : VikunjaTaskRelationRepositoryV2(client: client)

            try await repository.addRelation(kind: .subtask, otherTaskID: 2, toTask: 1)

            let request = try #require(await capture.lastRequest)
            #expect(request.httpMethod == method)
            #expect(request.url?.path == path)
        }
    }

    @Test
    func `remove relation succeeds across v1 AND v2 despite different response bodies`() async throws {
        let cases = [
            (200, "/api/v1/tasks/1/relations/blocked/3"),
            (204, "/api/v2/tasks/1/relations/blocked/3"),
        ]
        for (statusCode, path) in cases {
            let (session, _) = MockURLProtocol.makeSession(statusCode: statusCode, body: "")
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: TaskRelationRepositoryProtocol = path.contains("v1")
                ? VikunjaTaskRelationRepository(client: client)
                : VikunjaTaskRelationRepositoryV2(client: client)

            try await repository.removeRelation(kind: .blocked, otherTaskID: 3, fromTask: 1)
        }
    }

    @Test
    func `fetch current user GE ts the user and reads the nested default project`() async throws {
        let body = #"""
        {"id": 3, "username": "qa-user", "name": "QA User",
         "settings": {"default_project_id": 6, "week_start": 0}}
        """#
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: body)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaUserRepository(client: client)

        let user = try await repository.fetchCurrentUser()

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path == "/api/v1/user")
        #expect(user.defaultProjectID == 6)
    }

    // `VikunjaUserRepositoryV2` and the v1/v2 parity for
    // `UserRepositoryProtocol` are tested here for the same reason as
    // `VikunjaLabelRepository` above.

    private static let userV2Body = #"""
    {"id": 3, "username": "qa-user", "name": "QA User", "auth_provider": "local", "is_admin": false,
     "settings": {"default_project_id": 6, "week_start": 0}}
    """#

    @Test
    func `fetch current user v2 GE ts the user AND ignores v2 only fields`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: Self.userV2Body)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaUserRepositoryV2(client: client)

        let user = try await repository.fetchCurrentUser()

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path == "/api/v2/user")
        #expect(user.defaultProjectID == 6)
    }

    @Test
    func `fetch current user returns the same domain result across v1 AND v2`() async throws {
        let userV1Body = #"""
        {"id": 3, "username": "qa-user", "name": "QA User", "settings": {"default_project_id": 6}}
        """#
        let cases = [
            (userV1Body, "/api/v1/user"),
            (Self.userV2Body, "/api/v2/user"),
        ]
        for (body, path) in cases {
            let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: body)
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: UserRepositoryProtocol = path.contains("v1")
                ? VikunjaUserRepository(client: client)
                : VikunjaUserRepositoryV2(client: client)

            let user = try await repository.fetchCurrentUser()

            let expected = User(
                id: 3, username: "qa-user", name: "QA User", defaultProjectID: 6, quickAddMagicMode: .vikunja,
            )
            #expect(user == expected)
            #expect(await capture.lastRequest?.url?.path == path)
        }
    }

    @Test
    func `delete project DELET es the project by ID`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaProjectRepository(client: client)

        try await repository.delete(id: 7)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v1/projects/7")
    }

    // `VikunjaProjectRepositoryV2` is tested here for the same reason as
    // `VikunjaLabelRepository` above. Fixture bodies below include v2-only
    // fields (`identifier`, `max_permission`, `owner`, `created`, `updated`)
    // that `ProjectDTO` doesn't declare, verifying they're safely ignored
    // rather than causing a decode failure.

    private static let projectV2Body = #"""
    {
      "id": 1, "title": "Groceries", "description": "Weekly shop", "is_archived": false,
      "is_favorite": true, "parent_project_id": 0, "position": 1, "hex_color": "00ff00",
      "identifier": "GRO", "max_permission": 2, "owner": {"id": 3, "username": "sergio"},
      "created": "2026-01-01T00:00:00Z", "updated": "2026-01-02T00:00:00Z"
    }
    """#

    private static let projectV1Body = #"""
    {
      "id": 1, "title": "Groceries", "description": "Weekly shop", "is_archived": false,
      "is_favorite": true, "parent_project_id": 0, "position": 1, "hex_color": "00ff00"
    }
    """#

    /// What `projectV2Body`'s `"updated": "2026-01-02T00:00:00Z"` decodes to.
    /// `projectV1Body` carries no such field, so a v1 fetch/create decodes
    /// `updated` as `nil` — the two fixtures intentionally differ here.
    private static let projectV2UpdatedAt = Date(timeIntervalSince1970: 1_767_312_000)

    @Test
    func `moving a project to the root sends an explicit zero across v1 and v2`() async throws {
        for (body, path, method) in [
            (Self.projectV1Body, "/api/v1/projects/1", "POST"),
            (Self.projectV2Body, "/api/v2/projects/1", "PUT"),
        ] {
            let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: body)
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: ProjectRepositoryProtocol = method == "POST"
                ? VikunjaProjectRepository(client: client)
                : VikunjaProjectRepositoryV2(client: client)

            let project = try await repository.update(Project(id: 1, title: "Groceries", parentProjectID: nil))

            let request = try #require(await capture.lastRequest)
            let sentBody = try #require(request.httpBody)
            let payload = try #require(JSONSerialization.jsonObject(with: sentBody) as? [String: Any])
            #expect(request.httpMethod == method)
            #expect(request.url?.path == path)
            #expect(payload["parent_project_id"] as? Int == 0)
            #expect(project.parentProjectID == nil)
        }
    }

    @Test
    func `fetch projects v2 unwraps the envelope AND ignores v2 only fields`() async throws {
        let body = "{\"items\": [" + Self.projectV2Body
            + "], \"total\": 1, \"page\": 1, \"per_page\": 50, \"total_pages\": 1}"
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: body)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaProjectRepositoryV2(client: client)

        let projects = try await repository.fetchProjects()

        #expect(projects == [Project(
            id: 1, title: "Groceries", description: "Weekly shop",
            isArchived: false, isFavorite: true, parentProjectID: nil, position: 1, hexColor: "00ff00",
            updated: Self.projectV2UpdatedAt,
        )])
        let request = try #require(await capture.lastRequest)
        #expect(request.url?.path == "/api/v2/projects")
    }

    @Test
    func `create project v2 PO STs AND reads back the 201 response`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 201, body: Self.projectV2Body)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaProjectRepositoryV2(client: client)

        let created = try await repository.create(Project(id: 0, title: "Groceries"))

        #expect(created.id == 1)
        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/v2/projects")
    }

    @Test
    func `update project v2 PU ts to the projects endpoint`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: Self.projectV2Body)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaProjectRepositoryV2(client: client)

        _ = try await repository.update(Project(id: 1, title: "Groceries"))

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path == "/api/v2/projects/1")
    }

    @Test
    func `delete project v2 DELET es with an empty 204 response`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 204, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaProjectRepositoryV2(client: client)

        try await repository.delete(id: 7)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v2/projects/7")
    }

    // Parity test (migration recipe step 7): v1 and v2 must produce identical
    // domain results and identical `VikunjaError` mapping for the same
    // logical operation. No resource is considered migrated without this
    // passing. Lives here for the same shared-`MockURLProtocol`-state reason
    // as everything else in this suite.

    @Test
    func `fetch project is identical across v1 AND v2`() async throws {
        for (body, path) in [(Self.projectV1Body, "/api/v1/projects/1"), (Self.projectV2Body, "/api/v2/projects/1")] {
            let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: body)
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: ProjectRepositoryProtocol = path.contains("v1")
                ? VikunjaProjectRepository(client: client)
                : VikunjaProjectRepositoryV2(client: client)

            let project = try await repository.fetchProject(id: 1)

            #expect(project == Project(
                id: 1, title: "Groceries", description: "Weekly shop",
                isArchived: false, isFavorite: true, parentProjectID: nil, position: 1, hexColor: "00ff00",
                updated: path.contains("v1") ? nil : Self.projectV2UpdatedAt,
            ))
            #expect(await capture.lastRequest?.url?.path == path)
        }
    }

    @Test
    func `create project returns the same domain result across v1 AND v2 despite different status codes`() async throws {
        for (body, statusCode, path, method) in [
            (Self.projectV1Body, 200, "/api/v1/projects", "PUT"),
            (Self.projectV2Body, 201, "/api/v2/projects", "POST"),
        ] {
            let (session, capture) = MockURLProtocol.makeSession(statusCode: statusCode, body: body)
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: ProjectRepositoryProtocol = method == "PUT"
                ? VikunjaProjectRepository(client: client)
                : VikunjaProjectRepositoryV2(client: client)

            let created = try await repository.create(Project(id: 0, title: "Groceries"))

            #expect(created == Project(
                id: 1, title: "Groceries", description: "Weekly shop",
                isArchived: false, isFavorite: true, parentProjectID: nil, position: 1, hexColor: "00ff00",
                updated: method == "PUT" ? nil : Self.projectV2UpdatedAt,
            ))
            let request = try #require(await capture.lastRequest)
            #expect(request.httpMethod == method)
            #expect(request.url?.path == path)
        }
    }

    @Test
    func `delete project succeeds across v1 AND v2 despite different response bodies`() async throws {
        for (statusCode, body, path) in [
            (200, "", "/api/v1/projects/7"),
            (204, "", "/api/v2/projects/7"),
        ] {
            let (session, _) = MockURLProtocol.makeSession(statusCode: statusCode, body: body)
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: ProjectRepositoryProtocol = path.contains("v1")
                ? VikunjaProjectRepository(client: client)
                : VikunjaProjectRepositoryV2(client: client)

            try await repository.delete(id: 7)
        }
    }

    @Test
    func `fetch project maps A not found status identically across v1 AND v2`() async throws {
        for path in ["/api/v1/projects/1", "/api/v2/projects/1"] {
            let (session, _) = MockURLProtocol.makeSession(statusCode: 404, body: "")
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: ProjectRepositoryProtocol = path.contains("v1")
                ? VikunjaProjectRepository(client: client)
                : VikunjaProjectRepositoryV2(client: client)

            await #expect(throws: VikunjaError.notFound) {
                _ = try await repository.fetchProject(id: 1)
            }
        }
    }

    // `VikunjaTaskCommentRepository`/`VikunjaTaskCommentRepositoryV2` and
    // their v1/v2 parity are tested here for the same reason as
    // `VikunjaLabelRepository` above.

    private static let commentBody = #"""
    {"id": 1, "comment": "Looks good", "author": {"id": 7, "username": "alex", "name": "Alex"},
     "created": "2026-08-20T09:00:00Z", "updated": "2026-08-20T09:00:00Z"}
    """#

    @Test
    func `fetch comments v2 unwraps the envelope`() async throws {
        let body = "{\"items\": [" + Self.commentBody
            + "], \"total\": 1, \"page\": 1, \"per_page\": 50, \"total_pages\": 1}"
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: body)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskCommentRepositoryV2(client: client)

        let comments = try await repository.fetchComments(taskID: 1)

        #expect(comments.map(\.comment) == ["Looks good"])
        let request = try #require(await capture.lastRequest)
        #expect(request.url?.path == "/api/v2/tasks/1/comments")
    }

    @Test
    func `add comment v2 PO STs to the comments endpoint AND reads back the 201 response`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 201, body: Self.commentBody)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskCommentRepositoryV2(client: client)

        let created = try await repository.addComment("Looks good", toTask: 1)

        #expect(created.id == 1)
        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/v2/tasks/1/comments")
    }

    @Test
    func `update comment v2 PU ts then re fetches since the write response is unreliable`() async throws {
        // Simulates v2's real behavior on a live instance (tasks.sergiosuarez.dev):
        // the PUT response comes back with `author: null` and a zero-value
        // `created`, which would fail to decode as `CommentDTO` — the GET
        // response that follows carries the real, trustworthy data.
        let putResponse = #"""
        {"id": 1, "comment": "Looks good", "author": null,
         "created": "0001-01-01T00:00:00Z", "updated": "2026-09-23T18:43:51.011244355Z"}
        """#
        let (session, capture) = MockURLProtocol.makeSession(responses: [
            (200, putResponse),
            (200, Self.commentBody),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskCommentRepositoryV2(client: client)

        let updated = try await repository.updateComment(1, text: "Looks good", onTask: 1)

        #expect(updated.author.username == "alex")
        let requests = await capture.requests
        #expect(requests.count == 2)
        #expect(requests[0].httpMethod == "PUT")
        #expect(requests[0].url?.path == "/api/v2/tasks/1/comments/1")
        #expect(requests[1].httpMethod == "GET")
        #expect(requests[1].url?.path == "/api/v2/tasks/1/comments/1")
    }

    @Test
    func `delete comment v2 DELET es with an empty 204 response`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 204, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskCommentRepositoryV2(client: client)

        try await repository.deleteComment(1, fromTask: 1)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v2/tasks/1/comments/1")
    }

    @Test
    func `add comment returns the same domain result across v1 AND v2 despite different status codes`() async throws {
        let cases = [
            (200, "/api/v1/tasks/1/comments", "PUT"),
            (201, "/api/v2/tasks/1/comments", "POST"),
        ]
        for (statusCode, path, method) in cases {
            let (session, capture) = MockURLProtocol.makeSession(statusCode: statusCode, body: Self.commentBody)
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: TaskCommentRepositoryProtocol = method == "PUT"
                ? VikunjaTaskCommentRepository(client: client)
                : VikunjaTaskCommentRepositoryV2(client: client)

            let created = try await repository.addComment("Looks good", toTask: 1)

            #expect(created.id == 1)
            #expect(created.comment == "Looks good")
            let request = try #require(await capture.lastRequest)
            #expect(request.httpMethod == method)
            #expect(request.url?.path == path)
        }
    }

    @Test
    func `delete comment succeeds across v1 AND v2 despite different response bodies`() async throws {
        for (statusCode, path) in [(200, "/api/v1/tasks/1/comments/1"), (204, "/api/v2/tasks/1/comments/1")] {
            let (session, _) = MockURLProtocol.makeSession(statusCode: statusCode, body: "")
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: TaskCommentRepositoryProtocol = path.contains("v1")
                ? VikunjaTaskCommentRepository(client: client)
                : VikunjaTaskCommentRepositoryV2(client: client)

            try await repository.deleteComment(1, fromTask: 1)
        }
    }

    @Test
    func `data returns the response body untouched`() async throws {
        // A body that is not JSON — `data(_:)` must hand it back as-is
        // rather than trying to decode it.
        let raw = "%PDF-1.4 not json at all"
        let (session, _) = MockURLProtocol.makeSession(statusCode: 200, body: raw)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        let received = try await client.data(Endpoint(path: "/api/v1/tasks/1/attachments/2"))

        #expect(received == Data(raw.utf8))
    }

    @Test
    func `data maps unauthorized status to domain error`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 401, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        await #expect(throws: VikunjaError.unauthorized) {
            _ = try await client.data(Endpoint(path: "/api/v1/tasks/1/attachments/2"))
        }
    }

    // `VikunjaTaskAttachmentRepository` is tested here for the same reason as
    // `VikunjaLabelRepository` above — it shares `MockURLProtocol`'s static
    // state with this `.serialized` suite.

    @Test
    func `fetch attachments GE ts the tasks attachments endpoint`() async throws {
        let body = #"""
        [{"id":1,"task_id":42,"created_by":{"id":7,"username":"alex"},
          "file":{"id":100,"name":"a.pdf","mime":"application/pdf","size":10,"created":"2026-08-20T09:00:00Z"},
          "created":"2026-08-20T09:00:00Z"}]
        """#
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: body)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskAttachmentRepository(client: client)

        let attachments = try await repository.fetchAttachments(taskID: 42)

        #expect(attachments.map(\.fileName) == ["a.pdf"])
        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path == "/api/v1/tasks/42/attachments")
    }

    @Test
    func `upload attachment PU ts A multipart body to the attachments endpoint`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(
            statusCode: 200,
            // swiftlint:disable:next line_length
            body: #"{"errors":[],"success":[{"id":3,"task_id":42,"created_by":{"id":7,"username":"alex"},"file":{"id":102,"name":"notes.txt","mime":"text/plain","size":2,"created":"2026-08-22T10:15:00Z"},"created":"2026-08-22T10:15:00Z"}]}"#,
        )
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskAttachmentRepository(client: client)

        let created = try await repository.uploadAttachment(
            data: Data("hi".utf8), fileName: "notes.txt", mimeType: "text/plain", toTask: 42,
        )

        #expect(created.map(\.id) == [3])
        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path == "/api/v1/tasks/42/attachments")
        #expect(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
        let bodyData = try #require(request.httpBody)
        let sentBody = try #require(String(data: bodyData, encoding: .utf8))
        #expect(sentBody.contains(#"name="files"; filename="notes.txt""#))
        #expect(sentBody.contains("hi"))
    }

    @Test
    func `download attachment GE ts the raw bytes with the preview size query`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: "RAWBYTES")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskAttachmentRepository(client: client)

        let data = try await repository.downloadAttachment(2, fromTask: 42, previewSize: .sm)

        #expect(data == Data("RAWBYTES".utf8))
        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path == "/api/v1/tasks/42/attachments/2")
        #expect(request.url?.query == "preview_size=sm")
    }

    @Test
    func `delete attachment DELET es the attachment by ID`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskAttachmentRepository(client: client)

        try await repository.deleteAttachment(2, fromTask: 42)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v1/tasks/42/attachments/2")
    }

    @Test
    func `upload AND download attachment endpoints carry A longer timeout than A plain json endpoint`() {
        let form = MultipartFormData()
        let longTimeout = Endpoint.attachmentTransferTimeout
        let upload = VikunjaEndpoints.uploadTaskAttachment(taskID: 42, form: form)
        let download = VikunjaEndpoints.downloadTaskAttachment(taskID: 42, attachmentID: 2, previewSize: nil)
        let uploadV2 = VikunjaEndpoints.uploadTaskAttachmentV2(taskID: 42, form: form)
        let downloadV2 = VikunjaEndpoints.downloadTaskAttachmentV2(taskID: 42, attachmentID: 2, previewSize: nil)

        #expect(upload.timeoutInterval == longTimeout)
        #expect(download.timeoutInterval == longTimeout)
        #expect(uploadV2.timeoutInterval == longTimeout)
        #expect(downloadV2.timeoutInterval == longTimeout)
        #expect(VikunjaEndpoints.info().timeoutInterval == nil)
    }

    // `VikunjaTaskAttachmentRepositoryV2` and the v1/v2 parity for
    // `TaskAttachmentRepositoryProtocol` are tested here for the same reason
    // as `VikunjaLabelRepository` above.

    private static let attachmentV2Body = #"""
    {"id":1,"task_id":42,"created_by":{"id":7,"username":"alex"},
     "file":{"id":100,"name":"a.pdf","mime":"application/pdf","size":10,"created":"2026-08-20T09:00:00Z"},
     "created":"2026-08-20T09:00:00Z"}
    """#

    @Test
    func `fetch attachments v2 unwraps the envelope`() async throws {
        let body = "{\"items\": [" + Self.attachmentV2Body
            + "], \"total\": 1, \"page\": 1, \"per_page\": 50, \"total_pages\": 1}"
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: body)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskAttachmentRepositoryV2(client: client)

        let attachments = try await repository.fetchAttachments(taskID: 42)

        #expect(attachments.map(\.fileName) == ["a.pdf"])
        let request = try #require(await capture.lastRequest)
        #expect(request.url?.path == "/api/v2/tasks/42/attachments")
    }

    @Test
    func `upload attachment v2 PO STs A multipart body AND reads back the 201 response`() async throws {
        let body = "{\"errors\": [], \"success\": [" + Self.attachmentV2Body + "]}"
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 201, body: body)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskAttachmentRepositoryV2(client: client)

        let created = try await repository.uploadAttachment(
            data: Data("hi".utf8), fileName: "a.pdf", mimeType: "application/pdf", toTask: 42,
        )

        #expect(created.map(\.id) == [1])
        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/v2/tasks/42/attachments")
        #expect(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
        let bodyData = try #require(request.httpBody)
        let sentBody = try #require(String(data: bodyData, encoding: .utf8))
        #expect(sentBody.contains(#"name="files"; filename="a.pdf""#))
    }

    @Test
    func `download attachment v2 GE ts the raw bytes with the preview size query`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: "RAWBYTES")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskAttachmentRepositoryV2(client: client)

        let data = try await repository.downloadAttachment(2, fromTask: 42, previewSize: .sm)

        #expect(data == Data("RAWBYTES".utf8))
        let request = try #require(await capture.lastRequest)
        #expect(request.url?.path == "/api/v2/tasks/42/attachments/2")
        #expect(request.url?.query == "preview_size=sm")
    }

    @Test
    func `delete attachment v2 DELET es with an empty 204 response`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 204, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaTaskAttachmentRepositoryV2(client: client)

        try await repository.deleteAttachment(2, fromTask: 42)

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v2/tasks/42/attachments/2")
    }

    @Test
    func `upload attachment succeeds across v1 AND v2 despite different verbs`() async throws {
        let v1Body = #"{"errors":[],"success":[{"id":3,"task_id":42,"created_by":{"id":7,"username":"alex"},"#
            + #""file":{"id":102,"name":"notes.txt","mime":"text/plain","size":2,"created":"2026-08-22T10:15:00Z"},"#
            + #""created":"2026-08-22T10:15:00Z"}]}"#
        let v2Body = "{\"errors\": [], \"success\": [" + Self.attachmentV2Body + "]}"
        let cases = [
            (200, v1Body, "/api/v1/tasks/42/attachments", "PUT"),
            (201, v2Body, "/api/v2/tasks/42/attachments", "POST"),
        ]
        for (statusCode, body, path, method) in cases {
            let (session, capture) = MockURLProtocol.makeSession(statusCode: statusCode, body: body)
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: TaskAttachmentRepositoryProtocol = method == "PUT"
                ? VikunjaTaskAttachmentRepository(client: client)
                : VikunjaTaskAttachmentRepositoryV2(client: client)

            let created = try await repository.uploadAttachment(
                data: Data("hi".utf8), fileName: "notes.txt", mimeType: "text/plain", toTask: 42,
            )

            #expect(!created.isEmpty)
            let request = try #require(await capture.lastRequest)
            #expect(request.httpMethod == method)
            #expect(request.url?.path == path)
        }
    }

    @Test
    func `delete attachment succeeds across v1 AND v2 despite different response bodies`() async throws {
        for (statusCode, path) in [(200, "/api/v1/tasks/42/attachments/2"), (204, "/api/v2/tasks/42/attachments/2")] {
            let (session, _) = MockURLProtocol.makeSession(statusCode: statusCode, body: "")
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: TaskAttachmentRepositoryProtocol = path.contains("v1")
                ? VikunjaTaskAttachmentRepository(client: client)
                : VikunjaTaskAttachmentRepositoryV2(client: client)

            try await repository.deleteAttachment(2, fromTask: 42)
        }
    }

    @Test(arguments: [false, true])
    func `upload attachment detects a file size rejection from Vikunja or the proxy`(useV2: Bool) async throws {
        // Captured from Vikunja 2.8.0 with a 1 MB limit and a 2 MB file.
        let rejection = try Self.fixture("task-attachment-too-large")
        let responses = [(useV2 ? 201 : 200, rejection), (413, "Request Entity Too Large")]
        for (statusCode, body) in responses {
            let (session, _) = MockURLProtocol.makeSession(statusCode: statusCode, body: body)
            let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
            let repository: TaskAttachmentRepositoryProtocol = useV2
                ? VikunjaTaskAttachmentRepositoryV2(client: client)
                : VikunjaTaskAttachmentRepository(client: client)

            await #expect(throws: TaskAttachmentUploadError.tooLarge) {
                try await repository.uploadAttachment(
                    data: Data("fixture".utf8), fileName: "large.bin", mimeType: "application/octet-stream", toTask: 42,
                )
            }
        }
    }

    @Test
    func `sends the endpoints content type for A multipart body`() async throws {
        var form = MultipartFormData(boundary: "TESTBOUNDARY")
        form.addFile(name: "files", fileName: "a.txt", mimeType: "text/plain", data: Data("hi".utf8))
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: "{}")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        try await client.send(Endpoint.multipart(path: "/api/v1/tasks/1/attachments", method: .put, form: form))

        let request = try #require(await capture.lastRequest)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "multipart/form-data; boundary=TESTBOUNDARY")
        let sentBody = try #require(request.httpBody)
        #expect(String(data: sentBody, encoding: .utf8)?.contains(#"name="files"; filename="a.txt""#) == true)
    }

    // `VikunjaAuthService` and `PasswordSessionRefresher` are tested here for
    // the same reason as `VikunjaLabelRepository` above — they share
    // `MockURLProtocol`'s static state with this `.serialized` suite.

    @Test
    func `login with no refresh cookie stores A credential with no refresh token`() async throws {
        let (session, _) = try Self.makeAuthenticationSession(statusCode: 200, body: #"{"token":"pre-2.0-jwt"}"#)
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let apiClient = URLSessionAPIClient(baseURL: baseURL, session: session)
        let service = VikunjaAuthService(client: apiClient, baseURL: baseURL)

        let authSession = try await service.login(LoginCredentials(username: "sergio", password: "hunter2"))

        #expect(authSession.user.id == 3)
        #expect(authSession.user.username == "qa-user")
        let credential = try JSONDecoder().decode(PasswordSessionCredential.self, from: Data(authSession.token.utf8))
        #expect(credential.accessToken == "pre-2.0-jwt")
        #expect(credential.refreshToken == nil)
    }

    @Test
    func `login with A refresh cookie captures the refresh token`() async throws {
        let (session, _) = try Self.makeAuthenticationSession(
            statusCode: 200,
            body: #"{"token":"v2-jwt"}"#,
            headers: ["Set-Cookie": "vikunja_refresh_token=refresh-abc; Path=/api/v1/user/token/refresh; HttpOnly"],
        )
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let apiClient = URLSessionAPIClient(baseURL: baseURL, session: session)
        let service = VikunjaAuthService(client: apiClient, baseURL: baseURL)

        let authSession = try await service.login(LoginCredentials(username: "sergio", password: "hunter2"))

        #expect(authSession.user.id == 3)
        #expect(authSession.user.username == "qa-user")
        let credential = try JSONDecoder().decode(PasswordSessionCredential.self, from: Data(authSession.token.utf8))
        #expect(credential.accessToken == "v2-jwt")
        #expect(credential.refreshToken == "refresh-abc")
    }

    @Test
    func `bucket capacity rejection keeps its HTTP status instead of requiring TOTP`() async throws {
        let (session, _) = try Self.makeAuthenticationSession(statusCode: 412, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        await #expect(throws: VikunjaError.server(message: "", statusCode: 412)) {
            try await client.send(Endpoint(path: "/api/v2/projects/6/tasks", method: .post))
        }
    }

    @Test
    func `v2 login retains the 412 TOTP challenge`() async throws {
        let (session, _) = try Self.makeAuthenticationSession(statusCode: 412, body: "")
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        await #expect(throws: VikunjaError.totpRequired) {
            try await client.send(Endpoint(path: "/api/v2/login", method: .post))
        }
    }

    @Test
    func `login with A 412 response surfaces as totpRequired`() async throws {
        let (session, _) = try Self.makeAuthenticationSession(
            statusCode: 412, body: #"{"message":"Invalid totp passcode."}"#,
        )
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let apiClient = URLSessionAPIClient(baseURL: baseURL, session: session)
        let service = VikunjaAuthService(client: apiClient, baseURL: baseURL)

        await #expect(throws: VikunjaError.totpRequired) {
            _ = try await service.login(LoginCredentials(username: "sergio", password: "hunter2"))
        }
    }

    private static let oidcProvider = OIDCProvider(
        key: "authentik",
        name: "Authentik",
        authURL: URL(string: "https://auth.example.com/o/authorize/")!,
        clientID: "vikunja-client-id",
        scope: "openid email profile",
    )

    @Test
    func `login with oidc PO STs the provider key code scope and redirect url`() async throws {
        let (session, capture) = try Self.makeAuthenticationSession(statusCode: 200, body: #"{"token":"oidc-jwt"}"#)
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let apiClient = URLSessionAPIClient(baseURL: baseURL, session: session)
        let service = VikunjaAuthService(client: apiClient, baseURL: baseURL)
        let redirectURI = try #require(URL(string: "viku://oidc-callback"))

        _ = try await service.loginWithOIDC(provider: Self.oidcProvider, code: "auth-code", redirectURI: redirectURI)

        let request = await capture.requests.first
        #expect(request?.url?.path == "/api/v1/auth/openid/authentik/callback")
        let sentBody = try #require(request?.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: sentBody) as? [String: Any])
        #expect(json["code"] as? String == "auth-code")
        #expect(json["scope"] as? String == "openid email profile")
        #expect(json["redirect_url"] as? String == "viku://oidc-callback")
    }

    @Test
    func `login with oidc and no refresh cookie stores A credential with no refresh token`() async throws {
        let (session, _) = try Self.makeAuthenticationSession(statusCode: 200, body: #"{"token":"oidc-jwt"}"#)
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let apiClient = URLSessionAPIClient(baseURL: baseURL, session: session)
        let service = VikunjaAuthService(client: apiClient, baseURL: baseURL)
        let redirectURI = try #require(URL(string: "viku://oidc-callback"))

        let authSession = try await service.loginWithOIDC(
            provider: Self.oidcProvider,
            code: "auth-code",
            redirectURI: redirectURI,
        )

        #expect(authSession.user.id == 3)
        #expect(authSession.user.username == "qa-user")
        let credential = try JSONDecoder().decode(PasswordSessionCredential.self, from: Data(authSession.token.utf8))
        #expect(credential.accessToken == "oidc-jwt")
        #expect(credential.refreshToken == nil)
    }

    @Test
    func `login with oidc and A refresh cookie captures the refresh token`() async throws {
        let (session, _) = try Self.makeAuthenticationSession(
            statusCode: 200,
            body: #"{"token":"oidc-jwt"}"#,
            headers: ["Set-Cookie": "vikunja_refresh_token=refresh-abc; Path=/api/v1/user/token/refresh; HttpOnly"],
        )
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let apiClient = URLSessionAPIClient(baseURL: baseURL, session: session)
        let service = VikunjaAuthService(client: apiClient, baseURL: baseURL)
        let redirectURI = try #require(URL(string: "viku://oidc-callback"))

        let authSession = try await service.loginWithOIDC(
            provider: Self.oidcProvider,
            code: "auth-code",
            redirectURI: redirectURI,
        )

        #expect(authSession.user.id == 3)
        #expect(authSession.user.username == "qa-user")
        let credential = try JSONDecoder().decode(PasswordSessionCredential.self, from: Data(authSession.token.utf8))
        #expect(credential.accessToken == "oidc-jwt")
        #expect(credential.refreshToken == "refresh-abc")
    }

    // `VikunjaAuthServiceV2` and the v1/v2 parity for `AuthServiceProtocol`
    // are tested here for the same reason as `VikunjaLabelRepository` above.

    @Test
    func `login v2 PO STs to the v2 login endpoint`() async throws {
        let (session, capture) = try Self.makeAuthenticationSession(statusCode: 200, body: #"{"token":"v2-jwt"}"#)
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let apiClient = URLSessionAPIClient(baseURL: baseURL, session: session)
        let service = VikunjaAuthServiceV2(client: apiClient, baseURL: baseURL)

        let authSession = try await service.login(LoginCredentials(username: "sergio", password: "hunter2"))

        #expect(authSession.user.id == 3)
        #expect(authSession.user.username == "qa-user")
        let credential = try JSONDecoder().decode(PasswordSessionCredential.self, from: Data(authSession.token.utf8))
        #expect(credential.accessToken == "v2-jwt")
        let request = try #require(await capture.requests.first)
        #expect(request.url?.path == "/api/v2/login")
    }

    @Test
    func `login with oidc v2 PO STs to the v2 callback endpoint`() async throws {
        let (session, capture) = try Self.makeAuthenticationSession(statusCode: 200, body: #"{"token":"oidc-jwt"}"#)
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let apiClient = URLSessionAPIClient(baseURL: baseURL, session: session)
        let service = VikunjaAuthServiceV2(client: apiClient, baseURL: baseURL)
        let redirectURI = try #require(URL(string: "viku://oidc-callback"))

        _ = try await service.loginWithOIDC(provider: Self.oidcProvider, code: "auth-code", redirectURI: redirectURI)

        let request = try #require(await capture.requests.first)
        #expect(request.url?.path == "/api/v2/auth/openid/authentik/callback")
    }

    @Test(arguments: [
        ("oauth-token", "/api/v1/oauth/token", false),
        ("oauth-token-v2", "/api/v2/oauth/token", true),
    ])
    func `login with oauth redeems the code and stores both tokens`(
        fixture: String, path: String, v2: Bool,
    ) async throws {
        let tokenBody = try Self.fixture(fixture)
        let (session, capture) = try MockURLProtocol.makeSession(responses: [
            (statusCode: 200, body: tokenBody),
            (statusCode: 200, body: Self.fixture("user")),
        ])
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let apiClient = URLSessionAPIClient(baseURL: baseURL, session: session)
        let service: AuthServiceProtocol = v2
            ? VikunjaAuthServiceV2(client: apiClient, baseURL: baseURL)
            : VikunjaAuthService(client: apiClient, baseURL: baseURL)
        let request = try service.makeOAuthAuthorizationRequest(
            frontendURL: baseURL,
            clientID: "viku-ios",
            redirectURI: #require(URL(string: "vikunja-viku://oauth-callback")),
        )

        let authSession = try await service.loginWithOAuth(code: "auth-code", request: request)

        let expected = try JSONDecoder().decode(OAuthTokenResponseDTO.self, from: Data(tokenBody.utf8))
        let credential = try JSONDecoder().decode(PasswordSessionCredential.self, from: Data(authSession.token.utf8))
        #expect(credential.accessToken == expected.accessToken)
        #expect(credential.refreshToken == expected.refreshToken)
        #expect(authSession.user.id == 3)
        let requests = await capture.requests
        let tokenRequest = try #require(requests.first)
        #expect(tokenRequest.url?.path == path)
        #expect(tokenRequest.httpMethod == "POST")
        #expect(tokenRequest.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try #require(Self.bodyJSON(of: tokenRequest))
        #expect(body["grant_type"] as? String == "authorization_code")
        #expect(body["code"] as? String == "auth-code")
        #expect(body["code_verifier"] as? String == request.codeVerifier)
        #expect(requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer \(expected.accessToken)")
    }

    @Test(arguments: [false, true])
    func `login with oauth identifies a rejected sign-in code`(v2: Bool) async throws {
        let (session, _) = MockURLProtocol.makeSession(
            statusCode: 400,
            body: #"{"code":17004,"message":"The authorization code is invalid or has already been used."}"#,
        )
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let apiClient = URLSessionAPIClient(baseURL: baseURL, session: session)
        let service: AuthServiceProtocol = v2
            ? VikunjaAuthServiceV2(client: apiClient, baseURL: baseURL)
            : VikunjaAuthService(client: apiClient, baseURL: baseURL)
        let request = try service.makeOAuthAuthorizationRequest(
            frontendURL: baseURL,
            clientID: "viku-ios",
            redirectURI: #require(URL(string: "vikunja-viku://oauth-callback")),
        )

        await #expect(throws: OAuthAuthError.rejectedAuthorizationCode) {
            _ = try await service.loginWithOAuth(code: "used-code", request: request)
        }
    }

    private static func bodyJSON(of request: URLRequest) -> [String: Any]? {
        var data = request.httpBody
        if data == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            var collected = Data()
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                guard read > 0 else { break }
                collected.append(buffer, count: read)
            }
            data = collected
        }
        guard let data else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    @Test
    func `login returns the same domain result across v1 AND v2`() async throws {
        for path in ["/api/v1/login", "/api/v2/login"] {
            let (session, capture) = try Self.makeAuthenticationSession(statusCode: 200, body: #"{"token":"jwt"}"#)
            let baseURL = try #require(URL(string: "https://vikunja.example.com"))
            let apiClient = URLSessionAPIClient(baseURL: baseURL, session: session)
            let service: AuthServiceProtocol = path.contains("v1")
                ? VikunjaAuthService(client: apiClient, baseURL: baseURL)
                : VikunjaAuthServiceV2(client: apiClient, baseURL: baseURL)

            let authSession = try await service.login(LoginCredentials(username: "sergio", password: "hunter2"))

            let credentialData = Data(authSession.token.utf8)
            let credential = try JSONDecoder().decode(PasswordSessionCredential.self, from: credentialData)
            #expect(credential.accessToken == "jwt")
            #expect(await capture.requests.first?.url?.path == path)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `widget cancellation stops credential renewal without replacing or expiring the session`() async throws {
        let started = AsyncStream<Void>.makeStream()
        let stopped = AsyncStream<Void>.makeStream()
        HangingRenewalProtocol.started = { started.continuation.yield() }
        HangingRenewalProtocol.stopped = { stopped.continuation.yield() }
        defer {
            HangingRenewalProtocol.started = nil
            HangingRenewalProtocol.stopped = nil
            started.continuation.finish()
            stopped.continuation.finish()
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HangingRenewalProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .password)
        let jwt = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(-60).timeIntervalSince1970)
        let original = try PasswordRefresherFixtures.encode(accessToken: jwt, refreshToken: nil)
        let store = PasswordRefresherFixtures.FakeAccountStore(account: account, tokens: [account.id: original])
        let refresher = PasswordSessionRefresher(
            accountStore: store, session: session, cancelRefreshOnCancellation: true,
        )
        let request = Task { try await refresher.validToken(for: account) }
        var starts = started.stream.makeAsyncIterator()
        _ = await starts.next()
        request.cancel()
        await #expect(throws: CancellationError.self) { try await request.value }
        var stops = stopped.stream.makeAsyncIterator()
        #expect(await stops.next() != nil)
        #expect(try await store.token(forAccountID: account.id) == original)
        #expect(await store.updatedAccounts.isEmpty)
    }

    @Test
    func `password refresher passes an api token account through with no refresh attempt`() async throws {
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .apiToken)
        let store = PasswordRefresherFixtures.FakeAccountStore(account: account, tokens: [account.id: "raw-api-token"])
        let refresher = PasswordSessionRefresher(accountStore: store)

        let token = try await refresher.validToken(for: account)

        #expect(token == "raw-api-token")
    }

    @Test
    func `password refresher returns A not yet expired token with no network call`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"token":"new"}"#)
        let jwt = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(3600).timeIntervalSince1970)
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .password)
        let store = try PasswordRefresherFixtures.FakeAccountStore(
            account: account,
            tokens: [account.id: PasswordRefresherFixtures.encode(accessToken: jwt, refreshToken: nil)],
        )
        let refresher = PasswordSessionRefresher(accountStore: store, session: session)

        let token = try await refresher.validToken(for: account)

        #expect(token == jwt)
        #expect(await capture.requests.isEmpty)
    }

    @Test
    func `password refresher also renews an expiring oidc account's token`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"token":"renewed-jwt"}"#)
        let expiringJWT = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(10).timeIntervalSince1970)
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .oidc)
        let store = try PasswordRefresherFixtures.FakeAccountStore(
            account: account,
            tokens: [account.id: PasswordRefresherFixtures.encode(accessToken: expiringJWT, refreshToken: nil)],
        )
        let refresher = PasswordSessionRefresher(accountStore: store, session: session)

        let token = try await refresher.validToken(for: account)

        #expect(token == "renewed-jwt")
        let request = try #require(await capture.lastRequest)
        #expect(request.url?.path == "/api/v1/user/token")
    }

    @Test
    func `password refresher renews an expiring token with no refresh token via the bearer endpoint`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"token":"renewed-jwt"}"#)
        let expiringJWT = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(10).timeIntervalSince1970)
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .password)
        let store = try PasswordRefresherFixtures.FakeAccountStore(
            account: account,
            tokens: [account.id: PasswordRefresherFixtures.encode(accessToken: expiringJWT, refreshToken: nil)],
        )
        let refresher = PasswordSessionRefresher(accountStore: store, session: session)

        let token = try await refresher.validToken(for: account)

        #expect(token == "renewed-jwt")
        let request = try #require(await capture.lastRequest)
        #expect(request.url?.path == "/api/v1/user/token")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(expiringJWT)")
        let updated = try await store.token(forAccountID: account.id)
        #expect(try PasswordRefresherFixtures.decode(updated).accessToken == "renewed-jwt")
    }

    @Test
    func `password refresher renews an expiring token with A refresh token via the cookie endpoint`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(
            statusCode: 200,
            body: #"{"token":"rotated-jwt"}"#,
            headers: ["Set-Cookie": "vikunja_refresh_token=rotated-refresh"],
        )
        let expiringJWT = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(10).timeIntervalSince1970)
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .password)
        let credential = try PasswordRefresherFixtures.encode(accessToken: expiringJWT, refreshToken: "old-refresh")
        let store = PasswordRefresherFixtures.FakeAccountStore(account: account, tokens: [account.id: credential])
        let refresher = PasswordSessionRefresher(accountStore: store, session: session)

        let token = try await refresher.validToken(for: account)

        #expect(token == "rotated-jwt")
        let request = try #require(await capture.lastRequest)
        #expect(request.url?.path == "/api/v1/user/token/refresh")
        #expect(request.value(forHTTPHeaderField: "Cookie") == "vikunja_refresh_token=old-refresh")
        let updated = try await store.token(forAccountID: account.id)
        let decoded = try PasswordRefresherFixtures.decode(updated)
        #expect(decoded.accessToken == "rotated-jwt")
        #expect(decoded.refreshToken == "rotated-refresh")
    }

    @Test
    func `password refresher renews via v2 when the server supports apiV2`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(responses: [
            (200, #"{"version":"2.4.0"}"#),
            (200, #"{"token":"rotated-jwt"}"#),
        ])
        let expiringJWT = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(10).timeIntervalSince1970)
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .password)
        let credential = try PasswordRefresherFixtures.encode(accessToken: expiringJWT, refreshToken: "old-refresh")
        let store = PasswordRefresherFixtures.FakeAccountStore(account: account, tokens: [account.id: credential])
        let refresher = PasswordSessionRefresher(accountStore: store, session: session)

        let token = try await refresher.validToken(for: account)

        #expect(token == "rotated-jwt")
        let requests = await capture.requests
        #expect(requests.count == 2)
        #expect(requests[0].url?.path == "/api/v1/info")
        #expect(requests[1].url?.path == "/api/v2/user/token/refresh")
        #expect(requests[1].value(forHTTPHeaderField: "Cookie") == "vikunja_refresh_token=old-refresh")
    }

    @Test
    func `password refresher single flights concurrent refreshes for the same account`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"token":"renewed-jwt"}"#)
        let expiringJWT = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(10).timeIntervalSince1970)
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .password)
        let store = try PasswordRefresherFixtures.FakeAccountStore(
            account: account,
            tokens: [account.id: PasswordRefresherFixtures.encode(accessToken: expiringJWT, refreshToken: nil)],
        )
        let refresher = PasswordSessionRefresher(accountStore: store, session: session)

        async let first = refresher.validToken(for: account)
        async let second = refresher.validToken(for: account)
        async let third = refresher.validToken(for: account)
        let results = try await [first, second, third]

        #expect(results.allSatisfy { $0 == "renewed-jwt" })
        #expect(await capture.requests.count == 1)
    }

    @Test
    func `password refresher throws sessionExpired and flags the account when the refresh token is rejected`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 401, body: "")
        let expiringJWT = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(10).timeIntervalSince1970)
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .oidc)
        let credential = try PasswordRefresherFixtures.encode(accessToken: expiringJWT, refreshToken: "old-refresh")
        let store = PasswordRefresherFixtures.FakeAccountStore(account: account, tokens: [account.id: credential])
        let reporter = PasswordRefresherFixtures.FakeSessionExpiryReporter()
        let refresher = PasswordSessionRefresher(accountStore: store, session: session, sessionExpiryReporter: reporter)

        await #expect(throws: VikunjaError.sessionExpired) {
            try await refresher.validToken(for: account)
        }
        #expect(await store.updatedAccounts[account.id]?.needsReauthentication == true)
        #expect(await reporter.reportedAccountIDs == [account.id])
    }

    @Test
    func `password refresher falls back to the stale token on A transient refresh failure`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 500, body: "server hiccup")
        let expiringJWT = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(10).timeIntervalSince1970)
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .password)
        let credential = try PasswordRefresherFixtures.encode(accessToken: expiringJWT, refreshToken: "old-refresh")
        let store = PasswordRefresherFixtures.FakeAccountStore(account: account, tokens: [account.id: credential])
        let reporter = PasswordRefresherFixtures.FakeSessionExpiryReporter()
        let refresher = PasswordSessionRefresher(accountStore: store, session: session, sessionExpiryReporter: reporter)

        let token = try await refresher.validToken(for: account)

        #expect(token == expiringJWT)
        #expect(await store.updatedAccounts[account.id] == nil)
        #expect(await reporter.reportedAccountIDs.isEmpty)
    }

    @Test
    func `password refresher throws sessionExpired without A network call once already flagged`() async throws {
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .password, needsReauthentication: true)
        let credential = try PasswordRefresherFixtures.encode(accessToken: "whatever", refreshToken: "old-refresh")
        let store = PasswordRefresherFixtures.FakeAccountStore(account: account, tokens: [account.id: credential])
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"token":"renewed-jwt"}"#)
        let refresher = PasswordSessionRefresher(accountStore: store, session: session)

        await #expect(throws: VikunjaError.sessionExpired) {
            try await refresher.validToken(for: account)
        }
        #expect(await capture.requests.isEmpty)
    }

    @Test
    func `saved credentials supersede a flagged account captured by an existing repository`() async throws {
        let old = try PasswordRefresherFixtures.makeAccount(authMethod: .password, needsReauthentication: true)
        var current = old
        current.needsReauthentication = false
        let jwt = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(3600).timeIntervalSince1970)
        let credential = try PasswordRefresherFixtures.encode(accessToken: jwt, refreshToken: "new-refresh")
        let store = PasswordRefresherFixtures.FakeAccountStore(account: current, tokens: [current.id: credential])
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 401, body: "")
        let refresher = PasswordSessionRefresher(accountStore: store, session: session)
        #expect(try await refresher.validToken(for: old) == jwt)
        #expect(await capture.requests.isEmpty)
    }

    @Test(arguments: [200, 401])
    func `late renewal response cannot overwrite or expire a newly saved session`(status: Int) async throws {
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .password)
        let oldJWT = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(10).timeIntervalSince1970)
        let oldCredential = try PasswordRefresherFixtures.encode(accessToken: oldJWT, refreshToken: nil)
        let store = PasswordRefresherFixtures.FakeAccountStore(account: account, tokens: [account.id: oldCredential])
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        await store.setBeforeSessionUpdate {
            entered.continuation.finish()
            for await _ in release.stream {}
        }
        let (session, _) = MockURLProtocol.makeSession(statusCode: status, body: #"{"token":"old-renewal-result"}"#)
        let reporter = PasswordRefresherFixtures.FakeSessionExpiryReporter()
        let refresher = PasswordSessionRefresher(accountStore: store, session: session, sessionExpiryReporter: reporter)
        let request = Task { try await refresher.validToken(for: account) }
        for await _ in entered.stream {}
        let newJWT = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(3600).timeIntervalSince1970)
        let newCredential = try PasswordRefresherFixtures.encode(accessToken: newJWT, refreshToken: "new-refresh")
        try await store.updateAccount(account, token: newCredential)
        release.continuation.finish()
        #expect(try await request.value == newJWT)
        #expect(try await store.token(forAccountID: account.id) == newCredential)
        #expect(try await store.fetchAccounts().first?.needsReauthentication == false)
        #expect(await reporter.reportedAccountIDs.isEmpty)
    }

    // `VikunjaBucketRepository` is tested here for the same reason as
    // `VikunjaLabelRepository` above — it shares `MockURLProtocol`'s static
    // response queue, which races across suites that aren't this one.

    @Test(arguments: [false, true])
    func `API token validation reads the actual user with only the candidate bearer`(v2: Bool) async throws {
        let (session, capture) = try MockURLProtocol.makeSession(statusCode: 200, body: Self.fixture("user"))
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let client = URLSessionAPIClient(baseURL: baseURL, session: session)
        let service: AuthServiceProtocol = v2
            ? VikunjaAuthServiceV2(client: client, baseURL: baseURL)
            : VikunjaAuthService(client: client, baseURL: baseURL)
        let verified = try await service.loginWithAPIToken("candidate-token")
        #expect(verified.user.id == 3)
        #expect(verified.user.username == "qa-user")
        #expect(verified.token == "candidate-token")
        let request = try #require(await capture.lastRequest)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer candidate-token")
        #expect(request.url?.path == (v2 ? "/api/v2/user" : "/api/v1/user"))
    }

    @Test(arguments: [false, true])
    func `missing user permission fails token validation with actionable feedback`(v2: Bool) async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 403, body: "")
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let client = URLSessionAPIClient(baseURL: baseURL, session: session)
        let service: AuthServiceProtocol = v2
            ? VikunjaAuthServiceV2(client: client, baseURL: baseURL)
            : VikunjaAuthService(client: client, baseURL: baseURL)
        await #expect(throws: ConnectionIdentityError.userReadRequired) {
            _ = try await service.loginWithAPIToken("restricted-token")
        }
    }

    @Test
    func `a disconnected identity lookup remains a network failure instead of a permission error`() async throws {
        let (session, _) = MockURLProtocol.makeSession(failingWith: URLError(.notConnectedToInternet))
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let service = VikunjaAuthService(
            client: URLSessionAPIClient(baseURL: baseURL, session: session), baseURL: baseURL,
        )
        await #expect(throws: VikunjaError.offline) { _ = try await service.loginWithAPIToken("candidate") }
    }

    @Test(arguments: [false, true])
    func `legacy user identity is persisted even when lookup first renews its session`(expiresSoon: Bool) async throws {
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .password)
        let oldJWT = PasswordRefresherFixtures.makeJWT(
            exp: Date().addingTimeInterval(expiresSoon ? 10 : 3600).timeIntervalSince1970,
        )
        let credential = try PasswordRefresherFixtures.encode(accessToken: oldJWT, refreshToken: nil)
        let store = PasswordRefresherFixtures.FakeAccountStore(account: account, tokens: [account.id: credential])
        let newJWT = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(7200).timeIntervalSince1970)
        var responses: [MockURLProtocol.ScriptedResponse] = []
        if expiresSoon {
            let data = try JSONSerialization.data(withJSONObject: ["token": newJWT])
            try responses.append(.init(statusCode: 200, body: #require(String(data: data, encoding: .utf8))))
        }
        try responses.append(.init(statusCode: 200, body: Self.fixture("user")))
        let (session, capture) = MockURLProtocol.makeSession(responses: responses)
        let refresher = PasswordSessionRefresher(accountStore: store, session: session)
        let user = try await refresher.currentUser(for: account) { bearer in
            let client = URLSessionAPIClient(baseURL: account.baseURL, session: session, authTokenProvider: { bearer })
            return try await VikunjaUserRepository(client: client).fetchCurrentUser()
        }
        let bound = try #require(await store.fetchAccounts().first)
        #expect(user.id == 3)
        #expect(bound.userID == 3)
        #expect(bound.username == "qa-user")
        #expect(bound.id == account.id)
        let expectedBearer = expiresSoon ? newJWT : oldJWT
        let savedCredential = try await store.token(forAccountID: account.id)
        #expect(try PasswordRefresherFixtures.decode(savedCredential).accessToken == expectedBearer)
        #expect(await capture.lastRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer \(expectedBearer)")
        // In the renewal case, comparing with the pre-lookup credential would discard this valid identity.
        #expect(try await (store.token(forAccountID: account.id) != credential) == expiresSoon)
    }

    @Test
    func `late legacy user lookup cannot overwrite a login accepted during its request`() async throws {
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .apiToken)
        let store = PasswordRefresherFixtures.FakeAccountStore(account: account, tokens: [account.id: "original"])
        let refresher = PasswordSessionRefresher(accountStore: store)
        var newer = account
        newer.userID = 8
        newer.username = "newer-user"
        let accepted = newer
        await #expect(throws: ConnectionIdentityError.sessionChanged) {
            _ = try await refresher.currentUser(for: account) { _ in
                try await store.updateAccount(accepted, token: "newer-session")
                return User(id: 3, username: "qa-user")
            }
        }
        #expect(try await store.fetchAccounts().first == accepted)
        #expect(try await store.token(forAccountID: account.id) == "newer-session")
    }

    @Test
    func `failed legacy user lookup leaves identity unbound and credentials intact`() async throws {
        let account = try PasswordRefresherFixtures.makeAccount(authMethod: .apiToken)
        let store = PasswordRefresherFixtures.FakeAccountStore(account: account, tokens: [account.id: "original"])
        let refresher = PasswordSessionRefresher(accountStore: store)
        await #expect(throws: VikunjaError.offline) {
            _ = try await refresher.currentUser(for: account) { _ in throw VikunjaError.offline }
        }
        #expect(try await store.fetchAccounts().first == account)
        #expect(try await store.token(forAccountID: account.id) == "original")
    }

    private static func makeAuthenticationSession(
        statusCode: Int, body: String, headers: [String: String] = [:],
    ) throws -> (URLSession, RequestCapture) {
        try MockURLProtocol.makeSession(responses: [
            .init(statusCode: statusCode, body: body, headers: headers),
            .init(statusCode: 200, body: fixture("user")),
        ])
    }

    private static func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// Only the "list" view, no "kanban" one — used to exercise the
    /// no-Kanban-view error path.
    private static let projectViewsWithNoKanbanBody = #"""
    {"items": [{"id": 10, "project_id": 6, "title": "List", "view_kind": "list",
     "position": 1, "default_bucket_id": 0, "done_bucket_id": 0}],
     "total": 1, "page": 1, "per_page": 50, "total_pages": 1}
    """#

    @Test
    func `the Kanban catalog follows all pages and sorts only Kanban views by server position`() async throws {
        let fixture = try Data(Self.fixture("project-views").utf8)
        let envelope = try #require(JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        let items = try #require(envelope["items"] as? [[String: Any]])
        var secondView = items[1]
        secondView["id"] = 27
        secondView["title"] = "Support"
        secondView["position"] = 1.5
        func page(_ number: Int, items: [[String: Any]]) throws -> String {
            var page = envelope
            page["items"] = items
            page["page"] = number
            page["total"] = 3
            page["total_pages"] = 2
            page["per_page"] = 2
            return try #require(String(data: JSONSerialization.data(withJSONObject: page), encoding: .utf8))
        }
        let (session, capture) = try MockURLProtocol.makeSession(responses: [
            (200, page(1, items: items)), (200, page(2, items: [secondView])),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let views = try await VikunjaBucketRepository(client: client).fetchKanbanViews(projectID: 6)

        #expect(views == [
            KanbanViewSummary(id: 27, title: "Support"), KanbanViewSummary(id: 11, title: "Kanban"),
        ])
        #expect(await capture.requests.compactMap { $0.url?.query } == ["page=1", "page=2"])
    }

    @Test
    func `fetch buckets resolves the kanban view then unwraps buckets with their tasks`() async throws {
        let (session, capture) = try MockURLProtocol.makeSession(responses: [
            (200, Self.fixture("project-views")),
            (200, Self.fixture("buckets-with-tasks")),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaBucketRepository(client: client)

        let buckets = try await repository.fetchBuckets(projectID: 6)

        #expect(buckets.map(\.id) == [20, 22])
        #expect(buckets[0].isDoneBucket == false)
        #expect(buckets[1].isDoneBucket == true)
        #expect(buckets[0].tasks.map(\.title) == ["Write proposal"])

        let requests = await capture.requests
        #expect(requests.count == 2)
        #expect(requests[0].url?.path == "/api/v2/projects/6/views")
        #expect(requests[1].url?.path == "/api/v2/projects/6/views/11/buckets/tasks")
    }

    @Test
    func `fetch buckets loads remaining task pages independently of column totals`() async throws {
        let original = try Self.fixture("buckets-with-tasks")
        var first = try #require(JSONSerialization.jsonObject(with: Data(original.utf8)) as? [String: Any])
        var columns = try #require(first["items"] as? [[String: Any]])
        let task = try #require((columns[0]["tasks"] as? [[String: Any]])?.first)
        columns[0]["count"] = 51
        columns[0]["tasks"] = (1 ... 50).map { id in
            var copy = task
            copy["id"] = id
            return copy
        }
        first["items"] = columns
        let firstBody = try #require(String(data: JSONSerialization.data(withJSONObject: first), encoding: .utf8))
        var finalTask = task
        finalTask["id"] = 51
        columns[0]["tasks"] = [finalTask]
        columns[1]["tasks"] = NSNull()
        first["items"] = columns
        let nextBody = try #require(String(data: JSONSerialization.data(withJSONObject: first), encoding: .utf8))
        let (session, capture) = try MockURLProtocol.makeSession(responses: [
            (200, Self.fixture("project-views")), (200, firstBody), (200, nextBody),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        let buckets = try await VikunjaBucketRepository(client: client).fetchBuckets(projectID: 6)

        #expect(buckets[0].tasks.map(\.id) == (1 ... 51).map { EntityID.remote($0) })
        #expect(buckets[1].tasks.count == 1)
        #expect(buckets[1].isDoneBucket)
        let requests = await capture.requests
        #expect(requests.count == 3)
        #expect(requests[2].url?.query == "page=2")
    }

    @Test
    func `fetch buckets rejects incomplete task pages when counts become stale`() async throws {
        let body = try Self.fixture("buckets-with-tasks")
            .replacingOccurrences(of: "\"count\": 1", with: "\"count\": 51")
        var empty = try #require(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        var columns = try #require(empty["items"] as? [[String: Any]])
        for index in columns.indices {
            columns[index]["tasks"] = NSNull()
        }
        empty["items"] = columns
        let emptyBody = try #require(String(data: JSONSerialization.data(withJSONObject: empty), encoding: .utf8))
        let (session, capture) = try MockURLProtocol.makeSession(responses: [
            (200, Self.fixture("project-views")), (200, body), (200, emptyBody),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        await #expect(throws: VikunjaError.self) {
            _ = try await VikunjaBucketRepository(client: client).fetchBuckets(projectID: 6)
        }
        #expect(await capture.requests.count == 3)
    }

    @Test
    func `fetch buckets propagates failure on A later task page`() async throws {
        let body = try Self.fixture("buckets-with-tasks")
            .replacingOccurrences(of: "\"count\": 1", with: "\"count\": 51")
        let (session, _) = try MockURLProtocol.makeSession(responses: [
            (200, Self.fixture("project-views")), (200, body), (403, "forbidden"),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)

        await #expect(throws: VikunjaError.self) {
            _ = try await VikunjaBucketRepository(client: client).fetchBuckets(projectID: 6)
        }
    }

    @Test
    func `fetch buckets throws not found when the project has no kanban view`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 200, body: Self.projectViewsWithNoKanbanBody)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaBucketRepository(client: client)

        await #expect(throws: VikunjaError.notFound) {
            _ = try await repository.fetchBuckets(projectID: 6)
        }
    }

    @Test
    func `move task resolves the view then places the task in the target bucket`() async throws {
        let taskBucketBody = #"""
        {"task_id": 101, "bucket_id": 22, "project_view_id": 11,
         "task": {"id": 101, "title": "Ship release", "description": "", "done": true,
                   "due_date": "0001-01-01T00:00:00Z", "priority": 0, "project_id": 6},
         "bucket": {"id": 22, "title": "Done", "limit": 3, "tasks": null}}
        """#
        let (session, capture) = try MockURLProtocol.makeSession(responses: [
            (200, Self.fixture("project-views")),
            (200, taskBucketBody),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaBucketRepository(client: client)

        let moved = try await repository.moveTask(taskID: 101, toBucketID: 22, projectID: 6)

        #expect(moved.id == 101)
        #expect(moved.isDone == true)

        let requests = await capture.requests
        #expect(requests.count == 2)
        #expect(requests[1].httpMethod == "PUT")
        #expect(requests[1].url?.path == "/api/v2/projects/6/views/11/buckets/22/tasks")

        let sentBody = try #require(requests[1].httpBody)
        let sentJSON = try #require(JSONSerialization.jsonObject(with: sentBody) as? [String: Any])
        #expect(sentJSON["task_id"] as? Int == 101)
    }

    @Test
    func `create task posts bucket id directly, with no separate move call`() async throws {
        let createdTaskBody = #"""
        {"id": 102, "title": "New card", "description": "", "done": false,
         "due_date": "0001-01-01T00:00:00Z", "priority": 0, "project_id": 6}
        """#
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 201, body: createdTaskBody)
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        let repository = VikunjaBucketRepository(client: client)

        let created = try await repository.createTask(
            VikunjaTask(
                id: 0, title: "New card", description: "Edited offline", isDone: true, priority: .high, projectID: 6,
            ),
            bucketID: 20,
            projectID: 6,
        )

        #expect(created.id == 102)
        #expect(created.title == "New card")

        let requests = await capture.requests
        #expect(requests.count == 1)
        #expect(requests[0].httpMethod == "POST")
        #expect(requests[0].url?.path == "/api/v2/projects/6/tasks")

        let sentBody = try #require(requests[0].httpBody)
        let sentJSON = try #require(JSONSerialization.jsonObject(with: sentBody) as? [String: Any])
        #expect(sentJSON["title"] as? String == "New card")
        #expect(sentJSON["bucket_id"] as? Int == 20)
        #expect(sentJSON["description"] as? String == "Edited offline")
        #expect(sentJSON["done"] as? Bool == true)
        #expect(sentJSON["priority"] as? Int == 3)
    }

    @Test
    func `kanban creation does not automatically repeat a potentially accepted POST`() async throws {
        let (session, capture) = try MockURLProtocol.makeSession(responses: [
            (503, "Temporary failure"), (201, Self.fixture("task")),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        await #expect(throws: VikunjaError.self) {
            try await VikunjaBucketRepository(client: client).createTask(
                VikunjaTask(id: 0, title: "Once", projectID: 6), bucketID: 20, projectID: 6,
            )
        }
        #expect(await capture.requests.count == 1)
    }

    @Test
    func `movement pins the requested view instead of selecting another Kanban view`() async throws {
        let fixture = try Data(Self.fixture("project-views").utf8)
        var views = try #require(JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var items = try #require(views["items"] as? [[String: Any]])
        items[0]["view_kind"] = "kanban"
        views["items"] = items
        let body = try #require(String(data: JSONSerialization.data(withJSONObject: views), encoding: .utf8))
        let response = try "{\"task\":\(Self.fixture("task"))}"
        let (session, capture) = try MockURLProtocol.makeSession(responses: [(200, body), (200, response)])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        _ = try await VikunjaBucketRepository(client: client).moveTask(
            taskID: 100, toBucketID: 22, projectID: 6, viewID: 11,
        )
        #expect(await capture.requests.last?.url?.path == "/api/v2/projects/6/views/11/buckets/22/tasks")
    }

    @Test
    func `movement does not replay a possibly completed recurring task after a server failure`() async throws {
        let (session, capture) = try MockURLProtocol.makeSession(responses: [
            (200, Self.fixture("project-views")), (503, "Temporary failure"),
        ])
        let client = try URLSessionAPIClient(baseURL: #require(URL(string: "https://vikunja.example.com")), session: session)
        await #expect(throws: VikunjaError.self) {
            try await VikunjaBucketRepository(client: client).moveTask(
                taskID: 100, toBucketID: 22, projectID: 6, viewID: 11,
            )
        }
        #expect(await capture.requests.count == 2)
    }

    // MARK: - Sign-out

    @Test(arguments: [false, true])
    func `logout posts the session's own bearer to the matching API version`(v2: Bool) async throws {
        let (session, capture) = MockURLProtocol.makeSession(
            statusCode: 200, body: #"{"message":"Successfully logged out."}"#,
        )
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let client = URLSessionAPIClient(baseURL: baseURL, session: session)
        let service: AuthServiceProtocol = v2
            ? VikunjaAuthServiceV2(client: client, baseURL: baseURL)
            : VikunjaAuthService(client: client, baseURL: baseURL)

        try await service.logout(accessToken: "session-jwt")

        let request = try #require(await capture.lastRequest)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == (v2 ? "/api/v2/logout" : "/api/v1/user/logout"))
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer session-jwt")
    }

    @Test
    func `sign out uses a live access token with no network call`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: "{}")
        let jwt = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(600).timeIntervalSince1970)
        let stored = try PasswordSessionCredential(accessToken: jwt, refreshToken: "refresh").encodedForStorage()
        let refresher = try await PasswordSessionRefresher(
            accountStore: PasswordRefresherFixtures.makeEmptyAccountStore(), session: session,
        )

        let token = try await refresher.accessTokenForSignOut(
            storedCredential: stored, baseURL: #require(URL(string: "https://vikunja.example.com")),
        )

        #expect(token == jwt)
        #expect(await capture.requests.isEmpty)
    }

    @Test
    func `sign out renews an expired access token after the account is gone`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: #"{"token":"renewed-jwt"}"#)
        let jwt = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(-600).timeIntervalSince1970)
        let stored = try PasswordSessionCredential(accessToken: jwt, refreshToken: "refresh").encodedForStorage()
        let refresher = try await PasswordSessionRefresher(
            accountStore: PasswordRefresherFixtures.makeEmptyAccountStore(), session: session,
        )

        let token = try await refresher.accessTokenForSignOut(
            storedCredential: stored, baseURL: #require(URL(string: "https://vikunja.example.com")),
        )

        #expect(token == "renewed-jwt")
        let request = try #require(await capture.lastRequest)
        #expect(request.value(forHTTPHeaderField: "Cookie") == "vikunja_refresh_token=refresh")
    }

    @Test
    func `sign out reports a rejected renewal only to its caller`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 401, body: "{}")
        let jwt = PasswordRefresherFixtures.makeJWT(exp: Date().addingTimeInterval(-600).timeIntervalSince1970)
        let stored = try PasswordSessionCredential(accessToken: jwt, refreshToken: "refresh").encodedForStorage()
        let reporter = PasswordRefresherFixtures.FakeSessionExpiryReporter()
        let refresher = try await PasswordSessionRefresher(
            accountStore: PasswordRefresherFixtures.makeEmptyAccountStore(),
            session: session, sessionExpiryReporter: reporter,
        )
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))

        await #expect(throws: VikunjaError.unauthorized) {
            try await refresher.accessTokenForSignOut(storedCredential: stored, baseURL: baseURL)
        }
        #expect(await reporter.reportedAccountIDs.isEmpty)
    }

    @Test
    func `sign out finds no session behind an API token or a pre 2_0 login`() async throws {
        let (session, capture) = MockURLProtocol.makeSession(statusCode: 200, body: "{}")
        let refresher = try await PasswordSessionRefresher(
            accountStore: PasswordRefresherFixtures.makeEmptyAccountStore(), session: session,
        )
        let baseURL = try #require(URL(string: "https://vikunja.example.com"))
        let legacy = try PasswordSessionCredential(accessToken: "jwt", refreshToken: nil).encodedForStorage()

        #expect(try await refresher.accessTokenForSignOut(storedCredential: "tk_abc123", baseURL: baseURL) == nil)
        #expect(try await refresher.accessTokenForSignOut(storedCredential: legacy, baseURL: baseURL) == nil)
        #expect(await capture.requests.isEmpty)
    }

    // MARK: - Retry/backoff

    private func makeRetryClient(
        session: URLSession,
        retryPolicy: RetryPolicy,
        delayer: RetryDelaying,
    ) throws -> URLSessionAPIClient {
        try URLSessionAPIClient(
            baseURL: #require(URL(string: "https://vikunja.example.com")),
            session: session,
            authTokenProvider: { nil },
            retryPolicy: retryPolicy,
            delayer: delayer,
        )
    }

    @Test
    func `retries A rate limited request and succeeds once the server recovers`() async throws {
        let (session, _) = MockURLProtocol.makeSession(responses: [
            (statusCode: 429, body: ""),
            (statusCode: 200, body: #"{"version":"0.24.6"}"#),
        ])
        let delayer = FakeDelayer()
        let client = try makeRetryClient(
            session: session,
            retryPolicy: RetryPolicy(maxAttempts: 3, baseDelay: 0.01, maxDelay: 0.01),
            delayer: delayer,
        )

        let info: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())

        #expect(info.version == "0.24.6")
        #expect(delayer.delays.count == 1)
    }

    @Test
    func `retries A service unavailable response the same way as A rate limit`() async throws {
        let (session, _) = MockURLProtocol.makeSession(responses: [
            (statusCode: 503, body: ""),
            (statusCode: 200, body: #"{"version":"0.24.6"}"#),
        ])
        let delayer = FakeDelayer()
        let client = try makeRetryClient(
            session: session,
            retryPolicy: RetryPolicy(maxAttempts: 3, baseDelay: 0.01, maxDelay: 0.01),
            delayer: delayer,
        )

        let info: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())

        #expect(info.version == "0.24.6")
        #expect(delayer.delays.count == 1)
    }

    @Test
    func `waits for the servers retry after header instead of the default backoff`() async throws {
        let (session, _) = MockURLProtocol.makeSession(responses: [
            .init(statusCode: 429, body: "", headers: ["Retry-After": "5"]),
            .init(statusCode: 200, body: #"{"version":"0.24.6"}"#),
        ])
        let delayer = FakeDelayer()
        let client = try makeRetryClient(
            session: session,
            retryPolicy: RetryPolicy(maxAttempts: 3, baseDelay: 0.01, maxDelay: 0.01),
            delayer: delayer,
        )

        let _: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())

        #expect(delayer.delays == [.seconds(5)])
    }

    @Test
    func `gives up after exhausting every attempt and throws the rate limit error`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 429, body: "slow down")
        let delayer = FakeDelayer()
        let client = try makeRetryClient(
            session: session,
            retryPolicy: RetryPolicy(maxAttempts: 3, baseDelay: 0.01, maxDelay: 0.01),
            delayer: delayer,
        )

        await #expect(throws: VikunjaError.server(message: "slow down", statusCode: 429)) {
            let _: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())
        }
        #expect(delayer.delays.count == 2)
    }

    @Test
    func `does not retry A plain server error that isnt A rate limit or service unavailable`() async throws {
        let (session, _) = MockURLProtocol.makeSession(statusCode: 500, body: "internal server error")
        let delayer = FakeDelayer()
        let client = try makeRetryClient(
            session: session,
            retryPolicy: RetryPolicy(maxAttempts: 3, baseDelay: 0.01, maxDelay: 0.01),
            delayer: delayer,
        )

        await #expect(throws: VikunjaError.server(message: "internal server error", statusCode: 500)) {
            let _: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())
        }
        #expect(delayer.delays.isEmpty)
    }
}

/// Records every delay `sendRawWithResponse` asks for instead of actually
/// waiting it out, so the retry tests above run instantly regardless of how
/// long a retry's backoff would be in production.
private final class FakeDelayer: RetryDelaying, @unchecked Sendable {
    private(set) var delays: [Duration] = []

    func sleep(for duration: Duration) async throws {
        delays.append(duration)
    }
}

/// Shared helpers for the `PasswordSessionRefresher` tests above.
private enum PasswordRefresherFixtures {
    static func makeAccount(
        authMethod: InstanceAccount.AuthMethod,
        needsReauthentication: Bool = false,
    ) throws -> InstanceAccount {
        try InstanceAccount(
            displayName: "Home",
            baseURL: #require(URL(string: "https://vikunja.example.com")),
            authMethod: authMethod,
            needsReauthentication: needsReauthentication,
        )
    }

    /// The store as sign-out finds it: the account is already removed.
    static func makeEmptyAccountStore() async throws -> FakeAccountStore {
        let account = try makeAccount(authMethod: .password)
        let store = FakeAccountStore(account: account, tokens: [:])
        try await store.removeAccount(id: account.id)
        return store
    }

    static func makeJWT(exp: Double) -> String {
        let header = base64URL(Data(#"{"alg":"HS256"}"#.utf8))
        let payload = base64URL(Data(#"{"exp":\#(exp)}"#.utf8))
        return "\(header).\(payload).signature"
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func encode(accessToken: String, refreshToken: String?) throws -> String {
        let credential = PasswordSessionCredential(accessToken: accessToken, refreshToken: refreshToken)
        let data = try JSONEncoder().encode(credential)
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func decode(_ token: String?) throws -> PasswordSessionCredential {
        try JSONDecoder().decode(PasswordSessionCredential.self, from: Data((token ?? "").utf8))
    }

    actor FakeAccountStore: AccountStoreProtocol {
        private var tokens: [InstanceAccount.ID: String]
        /// Every account passed to `updateAccount`, keyed by id — lets a test
        /// inspect the metadata (e.g. `needsReauthentication`) a refresh
        /// persisted, which `tokens` alone can't show.
        private(set) var updatedAccounts: [InstanceAccount.ID: InstanceAccount] = [:]

        private var accounts: [InstanceAccount]

        init(account: InstanceAccount, tokens: [InstanceAccount.ID: String]) {
            self.accounts = [account]
            self.tokens = tokens
        }

        func fetchAccounts() async throws -> [InstanceAccount] {
            accounts
        }

        func activeAccount() async throws -> InstanceAccount? {
            nil
        }

        func addAccount(_ account: InstanceAccount, token: String) async throws {
            tokens[account.id] = token
        }

        func updateAccount(_ account: InstanceAccount, token: String?) async throws {
            if let index = accounts.firstIndex(where: { $0.id == account.id }) {
                accounts[index] = account
            }
            updatedAccounts[account.id] = account
            if let token {
                tokens[account.id] = token
            }
        }

        private var beforeSessionUpdate: (@Sendable () async -> Void)?

        func setBeforeSessionUpdate(_ action: @escaping @Sendable () async -> Void) {
            beforeSessionUpdate = action
        }

        func replaceSession(
            _ account: InstanceAccount, token: String, expected: InstanceAccount, matchingToken: String?,
        ) async throws {
            guard try await fetchAccounts().contains(expected),
                  try await self.token(forAccountID: expected.id) == matchingToken else {
                throw ConnectionIdentityError.sessionChanged
            }
            try expected.validateIdentity(of: account)
            try await updateAccount(account, token: token)
        }

        func updateSession(
            for account: InstanceAccount, matchingToken: String, token: String?, needsReauthentication: Bool,
        ) async -> Bool {
            await beforeSessionUpdate?()
            guard let index = accounts.firstIndex(where: { $0 == account }),
                  tokens[account.id] == matchingToken else { return false }
            var updated = account
            updated.needsReauthentication = needsReauthentication
            accounts[index] = updated
            updatedAccounts[account.id] = updated
            if let token {
                tokens[account.id] = token
            }
            return true
        }

        func removeAccount(id: InstanceAccount.ID) async throws {
            accounts.removeAll { $0.id == id }
            tokens[id] = nil
        }

        func setActiveAccount(id: InstanceAccount.ID) async throws {}

        func token(forAccountID id: InstanceAccount.ID) async throws -> String? {
            tokens[id]
        }
    }

    actor FakeSessionExpiryReporter: SessionExpiryReporting {
        private(set) var reportedAccountIDs: [InstanceAccount.ID] = []

        func reportSessionExpired(accountID: InstanceAccount.ID) async {
            reportedAccountIDs.append(accountID)
        }
    }
}

private final class HangingRenewalProtocol: URLProtocol {
    nonisolated(unsafe) static var started: (@Sendable () -> Void)?
    nonisolated(unsafe) static var stopped: (@Sendable () -> Void)?
    // swiftlint:disable:next static_over_final_class
    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    // swiftlint:disable:next static_over_final_class
    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.started?()
    }

    override func stopLoading() {
        Self.stopped?()
    }
}

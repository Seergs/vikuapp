import Foundation
import Testing
@testable import VikunjaCore

@Suite("OAuthLoginCoordinator")
@MainActor
struct OAuthLoginCoordinatorTests {
    private static let baseURL = URL(string: "https://tasks.example.com")!
    private static let redirectURI = URL(string: "vikunja-viku://oauth-callback")!
    private static let session = AuthSession(token: "opaque-blob", user: User(id: 7, username: "sergio"))

    @Test
    func `signs in with the code the instance returns for this attempt`() async throws {
        let authService = FakeOAuthAuthService(result: .success(Self.session))
        let authorizer = FakeAuthorizer { request in
            try Self.callback(code: "auth-code", state: request.state)
        }
        let coordinator = makeCoordinator(authService: authService, authorizer: authorizer)

        let session = try await coordinator.signIn()

        #expect(session == Self.session)
        #expect(authService.redeemedCodes == ["auth-code"])
        #expect(authorizer.callbackSchemes == ["vikunja-viku"])
        #expect(try authService.requestedFrontendURLs == [#require(URL(string: "https://web.example.com/"))])
        #expect(authService.requestedClientIDs == ["viku-ios"])
    }

    @Test
    func `falls back to the instance address when the server reports no frontend url`() async throws {
        let authService = FakeOAuthAuthService(result: .success(Self.session))
        let authorizer = FakeAuthorizer { request in
            try Self.callback(code: "auth-code", state: request.state)
        }
        let coordinator = makeCoordinator(
            authService: authService,
            authorizer: authorizer,
            capabilities: FakeOAuthCapabilities(version: "2.3.0", frontendURL: nil),
        )

        _ = try await coordinator.signIn()

        #expect(authService.requestedFrontendURLs == [Self.baseURL])
    }

    @Test
    func `refuses a server older than the oauth server without opening the browser`() async {
        let authorizer = FakeAuthorizer { _ in Self.redirectURI }
        let coordinator = makeCoordinator(
            authorizer: authorizer,
            capabilities: FakeOAuthCapabilities(version: "2.2.0", frontendURL: nil),
        )

        await #expect(throws: OAuthAuthError.unsupportedServer) {
            _ = try await coordinator.signIn()
        }
        #expect(authorizer.callbackSchemes.isEmpty)
    }

    @Test
    func `reports offline instead of unsupported when the instance can't be reached`() async {
        let authorizer = FakeAuthorizer { _ in Self.redirectURI }
        let coordinator = makeCoordinator(
            authorizer: authorizer,
            capabilities: FakeOAuthCapabilities(version: "2.3.0", frontendURL: nil, failure: .offline),
        )

        await #expect(throws: VikunjaError.offline) {
            _ = try await coordinator.signIn()
        }
        #expect(authorizer.callbackSchemes.isEmpty)
    }

    @Test
    func `passes a dismissed browser session through as canceled`() async {
        let authService = FakeOAuthAuthService(result: .success(Self.session))
        let authorizer = FakeAuthorizer { _ in throw OAuthAuthError.canceled }
        let coordinator = makeCoordinator(authService: authService, authorizer: authorizer)

        await #expect(throws: OAuthAuthError.canceled) {
            _ = try await coordinator.signIn()
        }
        #expect(authService.redeemedCodes.isEmpty)
    }

    @Test
    func `rejects a callback whose state belongs to another attempt`() async {
        let authService = FakeOAuthAuthService(result: .success(Self.session))
        let authorizer = FakeAuthorizer { _ in
            try Self.callback(code: "auth-code", state: "someone-else")
        }
        let coordinator = makeCoordinator(authService: authService, authorizer: authorizer)

        await #expect(throws: OAuthAuthError.stateMismatch) {
            _ = try await coordinator.signIn()
        }
        #expect(authService.redeemedCodes.isEmpty)
    }

    @Test
    func `surfaces the instance rejecting the code`() async {
        let authService = FakeOAuthAuthService(
            result: .failure(.server(message: "The authorization code is invalid", statusCode: 400)),
        )
        let authorizer = FakeAuthorizer { request in
            try Self.callback(code: "used", state: request.state)
        }
        let coordinator = makeCoordinator(authService: authService, authorizer: authorizer)

        await #expect(throws: VikunjaError.server(message: "The authorization code is invalid", statusCode: 400)) {
            _ = try await coordinator.signIn()
        }
    }

    @Test
    func `is available only on servers with the oauth server`() async {
        let current = makeCoordinator(capabilities: FakeOAuthCapabilities(version: "2.9.1", frontendURL: nil))
        let old = makeCoordinator(capabilities: FakeOAuthCapabilities(version: "2.2.9", frontendURL: nil))

        #expect(await current.isAvailable())
        #expect(await !old.isAvailable())
    }

    @Test(arguments: [
        "vikunja-viku://oauth-callback?state=expected",
        "vikunja-viku://oauth-callback?code=&state=expected",
        "vikunja-other://oauth-callback?code=auth-code&state=expected",
        "vikunja-viku://elsewhere?code=auth-code&state=expected",
    ])
    func `rejects a callback without a usable code for this redirect`(callback: String) throws {
        let request = OAuthAuthorizationRequest(
            authorizationURL: Self.baseURL, clientID: "viku-ios", redirectURI: Self.redirectURI,
            state: "expected", codeVerifier: "verifier",
        )

        #expect(throws: OAuthAuthError.missingAuthorizationCode) {
            _ = try OAuthLoginCoordinator.authorizationCode(from: #require(URL(string: callback)), for: request)
        }
    }

    private static func callback(code: String, state: String) throws -> URL {
        var components = URLComponents(url: redirectURI, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "code", value: code), URLQueryItem(name: "state", value: state)]
        guard let url = components?.url else { throw OAuthAuthError.missingAuthorizationCode }
        return url
    }

    private func makeCoordinator(
        authService: FakeOAuthAuthService = FakeOAuthAuthService(result: .success(Self.session)),
        authorizer: FakeAuthorizer = FakeAuthorizer { _ in Self.redirectURI },
        capabilities: FakeOAuthCapabilities = FakeOAuthCapabilities(
            version: "2.3.0", frontendURL: URL(string: "https://web.example.com/"),
        ),
    ) -> OAuthLoginCoordinator {
        authorizer.requestLookup = { authService.lastRequest }
        return OAuthLoginCoordinator(
            baseURL: Self.baseURL,
            authService: authService,
            capabilityProvider: capabilities,
            authorizer: authorizer,
            clientID: "viku-ios",
            redirectURI: Self.redirectURI,
        )
    }
}

private struct FakeOAuthCapabilities: CapabilityProvider {
    let version: String
    let frontendURL: URL?
    var failure: VikunjaError?

    func serverInfo() async throws -> VikunjaServerInfo {
        if let failure {
            throw failure
        }
        return VikunjaServerInfo(
            version: version, caldavEnabled: false, totpEnabled: false, registrationEnabled: false,
            frontendURL: frontendURL,
        )
    }

    func supports(_ feature: VikunjaFeature) async -> Bool {
        guard feature == .oauthServer, failure == nil, let parsed = ServerVersion(version) else { return false }
        return parsed >= ServerVersion(major: 2, minor: 3, patch: 0)
    }
}

private final class FakeOAuthAuthService: AuthServiceProtocol, @unchecked Sendable {
    let result: Result<AuthSession, VikunjaError>
    private(set) var lastRequest: OAuthAuthorizationRequest?
    private(set) var requestedFrontendURLs: [URL] = []
    private(set) var requestedClientIDs: [String] = []
    private(set) var redeemedCodes: [String] = []

    init(result: Result<AuthSession, VikunjaError>) {
        self.result = result
    }

    func makeOAuthAuthorizationRequest(
        frontendURL: URL,
        clientID: String,
        redirectURI: URL,
    ) throws -> OAuthAuthorizationRequest {
        requestedFrontendURLs.append(frontendURL)
        requestedClientIDs.append(clientID)
        let request = OAuthAuthorizationRequest(
            authorizationURL: frontendURL.appendingPathComponent("oauth/authorize"),
            clientID: clientID,
            redirectURI: redirectURI,
            state: "state-\(requestedFrontendURLs.count)",
            codeVerifier: "verifier",
        )
        lastRequest = request
        return request
    }

    func loginWithOAuth(code: String, request _: OAuthAuthorizationRequest) async throws -> AuthSession {
        redeemedCodes.append(code)
        return try result.get()
    }

    func login(_: LoginCredentials) async throws -> AuthSession {
        throw VikunjaError.unauthorized
    }

    func loginWithAPIToken(_: String) async throws -> AuthSession {
        throw VikunjaError.unauthorized
    }

    func loginWithOIDC(provider _: OIDCProvider, code _: String, redirectURI _: URL) async throws -> AuthSession {
        throw VikunjaError.unauthorized
    }

    func logout(accessToken _: String) async throws {}
}

@MainActor
private final class FakeAuthorizer: OAuthAuthorizing, @unchecked Sendable {
    private let respond: (OAuthAuthorizationRequest) throws -> URL
    var requestLookup: () -> OAuthAuthorizationRequest? = { nil }
    private(set) var callbackSchemes: [String] = []

    init(respond: @escaping (OAuthAuthorizationRequest) throws -> URL) {
        self.respond = respond
    }

    func authorize(url _: URL, callbackScheme: String) async throws -> URL {
        callbackSchemes.append(callbackScheme)
        guard let request = requestLookup() else { throw OAuthAuthError.missingAuthorizationCode }
        return try respond(request)
    }

    func cancel() {}
}

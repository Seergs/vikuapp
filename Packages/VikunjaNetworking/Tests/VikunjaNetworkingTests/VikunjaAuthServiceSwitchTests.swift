import Foundation
import Testing
import VikunjaCore
@testable import VikunjaNetworking

struct VikunjaAuthServiceSwitchTests {
    private static let oidcProvider = OIDCProvider(
        key: "authentik",
        name: "Authentik",
        authURL: URL(string: "https://auth.example.com/o/authorize/")!,
        clientID: "vikunja-client-id",
        scope: "openid email profile",
    )

    @Test
    func `delegates login to v1 when the capability provider does not support apiV2`() async throws {
        let v1 = SpyAuthService(label: "v1")
        let v2 = SpyAuthService(label: "v2")
        let capabilityProvider = FakeAuthCapabilityProvider(supportsAPIV2: false)
        let service = VikunjaAuthServiceSwitch(v1: v1, v2: v2, capabilityProvider: capabilityProvider)

        let session = try await service.login(LoginCredentials(username: "sergio", password: "hunter2"))

        #expect(session.token == "v1")
        #expect(v1.loginCallCount == 1)
        #expect(v2.loginCallCount == 0)
    }

    @Test
    func `delegates login to v2 when the capability provider supports apiV2`() async throws {
        let v1 = SpyAuthService(label: "v1")
        let v2 = SpyAuthService(label: "v2")
        let capabilityProvider = FakeAuthCapabilityProvider(supportsAPIV2: true)
        let service = VikunjaAuthServiceSwitch(v1: v1, v2: v2, capabilityProvider: capabilityProvider)

        let session = try await service.login(LoginCredentials(username: "sergio", password: "hunter2"))

        #expect(session.token == "v2")
        #expect(v1.loginCallCount == 0)
        #expect(v2.loginCallCount == 1)
    }

    @Test
    func `delegates loginWithOIDC based on capability too`() async throws {
        let v1 = SpyAuthService(label: "v1")
        let v2 = SpyAuthService(label: "v2")
        let capabilityProvider = FakeAuthCapabilityProvider(supportsAPIV2: true)
        let service = VikunjaAuthServiceSwitch(v1: v1, v2: v2, capabilityProvider: capabilityProvider)
        let redirectURI = try #require(URL(string: "viku://oidc-callback"))

        _ = try await service.loginWithOIDC(provider: Self.oidcProvider, code: "auth-code", redirectURI: redirectURI)

        #expect(v1.loginWithOIDCCallCount == 0)
        #expect(v2.loginWithOIDCCallCount == 1)
    }

    @Test
    func `delegates loginWithOAuth based on capability too`() async throws {
        let v1 = SpyAuthService(label: "v1")
        let v2 = SpyAuthService(label: "v2")
        let service = VikunjaAuthServiceSwitch(
            v1: v1, v2: v2, capabilityProvider: FakeAuthCapabilityProvider(supportsAPIV2: true),
        )
        let frontend = try #require(URL(string: "https://tasks.example.com/"))
        let redirectURI = try #require(URL(string: "vikunja-viku://oauth-callback"))

        let request = try service.makeOAuthAuthorizationRequest(
            frontendURL: frontend, clientID: "viku-ios", redirectURI: redirectURI,
        )
        let session = try await service.loginWithOAuth(code: "auth-code", request: request)

        #expect(session.token == "v2")
        #expect(v1.loginWithOAuthCallCount == 0)
        #expect(v2.loginWithOAuthCallCount == 1)
        #expect(v1.makeOAuthRequestCallCount + v2.makeOAuthRequestCallCount == 1)
    }

    @Test
    func `API token verification routes to the current server API`() async throws {
        let v1 = SpyAuthService(label: "v1")
        let v2 = SpyAuthService(label: "v2")
        let capabilityProvider = FakeAuthCapabilityProvider(supportsAPIV2: true)
        let service = VikunjaAuthServiceSwitch(v1: v1, v2: v2, capabilityProvider: capabilityProvider)

        let session = try await service.loginWithAPIToken("raw-token")

        #expect(session.token == "raw-token")
        #expect(v1.loginWithAPITokenCallCount == 0)
        #expect(v2.loginWithAPITokenCallCount == 1)
    }

    @Test(arguments: [true, false])
    func `delegates logout based on capability too`(supportsAPIV2: Bool) async throws {
        let v1 = SpyAuthService(label: "v1")
        let v2 = SpyAuthService(label: "v2")
        let service = VikunjaAuthServiceSwitch(
            v1: v1, v2: v2, capabilityProvider: FakeAuthCapabilityProvider(supportsAPIV2: supportsAPIV2),
        )

        try await service.logout(accessToken: "jwt")

        #expect(v1.loggedOutTokens == (supportsAPIV2 ? [] : ["jwt"]))
        #expect(v2.loggedOutTokens == (supportsAPIV2 ? ["jwt"] : []))
    }
}

private final class SpyAuthService: AuthServiceProtocol, @unchecked Sendable {
    let label: String
    private(set) var loginCallCount = 0
    private(set) var loginWithAPITokenCallCount = 0
    private(set) var loginWithOIDCCallCount = 0
    private(set) var makeOAuthRequestCallCount = 0
    private(set) var loginWithOAuthCallCount = 0
    private(set) var loggedOutTokens: [String] = []

    init(label: String) {
        self.label = label
    }

    func login(_ credentials: LoginCredentials) async throws -> AuthSession {
        loginCallCount += 1
        return AuthSession(token: label, user: User(id: 1, username: credentials.username))
    }

    func loginWithAPIToken(_ token: String) async throws -> AuthSession {
        loginWithAPITokenCallCount += 1
        return AuthSession(token: token, user: User(id: 1, username: ""))
    }

    func loginWithOIDC(provider: OIDCProvider, code: String, redirectURI: URL) async throws -> AuthSession {
        loginWithOIDCCallCount += 1
        return AuthSession(token: label, user: User(id: 1, username: ""))
    }

    func makeOAuthAuthorizationRequest(
        frontendURL: URL,
        clientID: String,
        redirectURI: URL,
    ) throws -> OAuthAuthorizationRequest {
        makeOAuthRequestCallCount += 1
        return OAuthAuthorizationRequest(
            authorizationURL: frontendURL, clientID: clientID, redirectURI: redirectURI,
            state: label, codeVerifier: label,
        )
    }

    func loginWithOAuth(code: String, request: OAuthAuthorizationRequest) async throws -> AuthSession {
        loginWithOAuthCallCount += 1
        return AuthSession(token: label, user: User(id: 1, username: ""))
    }

    func logout(accessToken: String) async throws {
        loggedOutTokens.append(accessToken)
    }
}

private struct FakeAuthCapabilityProvider: CapabilityProvider {
    let supportsAPIV2: Bool

    func serverInfo() async throws -> VikunjaServerInfo {
        VikunjaServerInfo(version: "2.4.0", caldavEnabled: false, totpEnabled: false, registrationEnabled: false)
    }

    func supports(_ feature: VikunjaFeature) async -> Bool {
        switch feature {
        case .apiV2:
            supportsAPIV2
        default:
            false
        }
    }
}

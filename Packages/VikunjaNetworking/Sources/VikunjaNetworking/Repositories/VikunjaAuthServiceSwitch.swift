import Foundation
import VikunjaCore

/// Routes `login(_:)`/`loginWithOIDC(...)` to the v1 or v2 concrete service
/// based on `CapabilityProvider.supports(.apiV2)` — see
/// `VikunjaProjectRepositorySwitch` for the full rationale (identical
/// pattern, applied here to `AuthServiceProtocol` instead of a
/// `Repositories/` type since login is the one thing
/// `InstanceClientFactoryProtocol` builds without a resource protocol).
/// API-token validation also routes to the appropriate current-user endpoint.
final class VikunjaAuthServiceSwitch: AuthServiceProtocol {
    private let v1: AuthServiceProtocol
    private let v2: AuthServiceProtocol
    private let capabilityProvider: CapabilityProvider

    init(v1: AuthServiceProtocol, v2: AuthServiceProtocol, capabilityProvider: CapabilityProvider) {
        self.v1 = v1
        self.v2 = v2
        self.capabilityProvider = capabilityProvider
    }

    private func resolve() async -> AuthServiceProtocol {
        await capabilityProvider.supports(.apiV2) ? v2 : v1
    }

    func login(_ credentials: LoginCredentials) async throws -> AuthSession {
        try await resolve().login(credentials)
    }

    func loginWithAPIToken(_ token: String) async throws -> AuthSession {
        try await resolve().loginWithAPIToken(token)
    }

    func loginWithOIDC(provider: OIDCProvider, code: String, redirectURI: URL) async throws -> AuthSession {
        try await resolve().loginWithOIDC(provider: provider, code: code, redirectURI: redirectURI)
    }

    /// No network call and no version difference: the authorization page is
    /// the same for both API versions.
    func makeOAuthAuthorizationRequest(
        frontendURL: URL,
        clientID: String,
        redirectURI: URL,
    ) throws -> OAuthAuthorizationRequest {
        try v1.makeOAuthAuthorizationRequest(frontendURL: frontendURL, clientID: clientID, redirectURI: redirectURI)
    }

    func loginWithOAuth(code: String, request: OAuthAuthorizationRequest) async throws -> AuthSession {
        try await resolve().loginWithOAuth(code: code, request: request)
    }

    func logout(accessToken: String) async throws {
        try await resolve().logout(accessToken: accessToken)
    }
}

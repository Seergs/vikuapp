import Foundation

public protocol AuthServiceProtocol: Sendable {
    /// Every successful authentication includes the real, server-verified current user.
    /// Identity lookup failures must fail authentication before any credential is persisted.
    /// For a password login, `AuthSession.token` is an opaque persisted-
    /// credential blob (not the raw JWT) — callers must only pass it through
    /// to `AccountStoreProtocol`, never parse it, exactly as they already
    /// treat an API token string.
    func login(_ credentials: LoginCredentials) async throws -> AuthSession
    func loginWithAPIToken(_ token: String) async throws -> AuthSession
    /// Exchanges an OIDC authorization code for a Vikunja session.
    /// `redirectURI` must be the exact URI used in the authorization request
    /// that produced `code` — Vikunja's backend forwards it to the
    /// provider's token endpoint, which requires an exact match. The
    /// returned `AuthSession.token` is the same opaque persisted-credential
    /// shape `login(_:)` returns; see its doc comment.
    func loginWithOIDC(provider: OIDCProvider, code: String, redirectURI: URL) async throws -> AuthSession
    /// Starts a sign-in through the instance's own OAuth authorization
    /// server (`VikunjaFeature.oauthServer`): generates this attempt's PKCE
    /// verifier and `state`, and builds the authorization page URL under
    /// `frontendURL` (the instance's web frontend, which hosts that page).
    /// No network call; callers check the capability first.
    func makeOAuthAuthorizationRequest(
        frontendURL: URL,
        clientID: String,
        redirectURI: URL,
    ) throws -> OAuthAuthorizationRequest
    /// Redeems the authorization `code` the instance returned for `request`
    /// for a Vikunja session. The returned `AuthSession.token` is the same
    /// opaque persisted-credential shape `login(_:)` returns, and renews
    /// through the same refresh path: the server backs an OAuth sign-in with
    /// an ordinary session.
    func loginWithOAuth(code: String, request: OAuthAuthorizationRequest) async throws -> AuthSession
    /// Ends the server session `accessToken` belongs to, so it leaves the
    /// user's session list and its refresh token stops working. Takes the raw
    /// JWT, not the opaque `AuthSession.token`: by the time this runs the
    /// account may already be gone from this device. Never call it with an
    /// API token, which has no session behind it.
    func logout(accessToken: String) async throws
}

public struct AuthSession: Equatable, Sendable {
    public let token: String
    public let user: User

    public init(token: String, user: User) {
        self.token = token
        self.user = user
    }
}

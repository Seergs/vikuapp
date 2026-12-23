import Foundation

/// Signs in through an instance's own OAuth authorization server
/// (`VikunjaFeature.oauthServer`, 2.3.0+): opens the instance's sign-in page
/// in a browser session, where the person uses whatever method the instance
/// offers (password, LDAP, an OpenID Connect provider, two-factor), then
/// redeems the returned code for a session.
///
/// The result is an ordinary `AuthSession`, stored and renewed exactly like
/// a password login's. Shared by `Features/Onboarding` and
/// `Features/Settings` the same way `PasswordLoginCoordinator` is.
///
/// Requires a connection: the instance's `/info` decides whether the flow is
/// available, and both the page and the code exchange live on the server.
public final class OAuthLoginCoordinator: Sendable {
    private let baseURL: URL
    private let authService: AuthServiceProtocol
    private let capabilityProvider: CapabilityProvider
    private let authorizer: OAuthAuthorizing
    private let clientID: String
    private let redirectURI: URL

    /// - Parameters:
    ///   - baseURL: The instance address, used for the authorization page
    ///     when the server reports no separate frontend URL.
    ///   - clientID: Identifies this app to the instance. Vikunja doesn't
    ///     register clients, so any stable value works.
    ///   - redirectURI: Must use a `vikunja-` prefixed custom scheme; the
    ///     server rejects any other.
    public init(
        baseURL: URL,
        authService: AuthServiceProtocol,
        capabilityProvider: CapabilityProvider,
        authorizer: OAuthAuthorizing,
        clientID: String,
        redirectURI: URL,
    ) {
        self.baseURL = baseURL
        self.authService = authService
        self.capabilityProvider = capabilityProvider
        self.authorizer = authorizer
        self.clientID = clientID
        self.redirectURI = redirectURI
    }

    /// Whether the instance offers this sign-in. `false` when it can't be
    /// reached, like every other capability check.
    public func isAvailable() async -> Bool {
        await capabilityProvider.supports(.oauthServer)
    }

    /// Runs the whole flow and returns the new session without storing it.
    ///
    /// - Parameter onAuthorized: Runs once the person is back from the
    ///   instance's page with a valid code, before the code is redeemed.
    ///   Anything thrown after it means they signed in but the connection
    ///   couldn't be finished.
    /// - Throws: `OAuthAuthError` for browser and callback problems (check
    ///   `.canceled` first: it isn't a failure), the instance's
    ///   `VikunjaError` when it can't be reached or rejects the code, and
    ///   `CancellationError` when the calling task was cancelled.
    public func signIn(onAuthorized: @MainActor @Sendable () -> Void = {}) async throws -> AuthSession {
        // Reading the info first keeps "offline" from turning into
        // `.unsupportedServer`: `supports(_:)` reports `false` on failure.
        let info = try await capabilityProvider.serverInfo()
        guard await capabilityProvider.supports(.oauthServer) else { throw OAuthAuthError.unsupportedServer }
        guard let callbackScheme = redirectURI.scheme else { throw OAuthAuthError.missingAuthorizationCode }

        let request = try authService.makeOAuthAuthorizationRequest(
            frontendURL: info.frontendURL ?? baseURL,
            clientID: clientID,
            redirectURI: redirectURI,
        )
        try Task.checkCancellation()
        let callback = try await authorizer.authorize(url: request.authorizationURL, callbackScheme: callbackScheme)
        let code = try Self.authorizationCode(from: callback, for: request)
        try Task.checkCancellation()
        await onAuthorized()
        return try await authService.loginWithOAuth(code: code, request: request)
    }

    /// Accepts the callback only when it targets this attempt's redirect URI
    /// and echoes its `state`.
    static func authorizationCode(from callback: URL, for request: OAuthAuthorizationRequest) throws -> String {
        guard let components = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == request.redirectURI.scheme?.lowercased(),
              components.host?.lowercased() == request.redirectURI.host?.lowercased()
        else { throw OAuthAuthError.missingAuthorizationCode }

        let items = components.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == request.state else {
            throw OAuthAuthError.stateMismatch
        }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw OAuthAuthError.missingAuthorizationCode
        }
        return code
    }
}

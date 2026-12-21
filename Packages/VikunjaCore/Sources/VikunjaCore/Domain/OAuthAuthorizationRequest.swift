import Foundation

/// One OAuth 2.0 authorization code + PKCE attempt against a Vikunja
/// instance's built-in authorization server: the page to open in a browser
/// session, plus the values needed to validate the callback and redeem its
/// code afterwards. Built by `AuthServiceProtocol.makeOAuthAuthorizationRequest`
/// and handed back unchanged to `AuthServiceProtocol.loginWithOAuth`.
///
/// `codeVerifier` is a per-attempt secret: keep the request in memory for the
/// duration of the sign-in only, never persist or log it.
public struct OAuthAuthorizationRequest: Equatable, Sendable {
    /// The instance's authorization page, with every OAuth parameter applied.
    public let authorizationURL: URL
    public let clientID: String
    /// Where the instance sends the browser back with `code` and `state`.
    public let redirectURI: URL
    /// Echoed back on the callback; a mismatch means the callback doesn't
    /// belong to this attempt.
    public let state: String
    public let codeVerifier: String

    public init(authorizationURL: URL, clientID: String, redirectURI: URL, state: String, codeVerifier: String) {
        self.authorizationURL = authorizationURL
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.state = state
        self.codeVerifier = codeVerifier
    }
}

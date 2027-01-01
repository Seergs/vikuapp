import Foundation

/// Presents an instance's OAuth authorization page in a system browser
/// session and waits for it to redirect back to the app. Only the browser
/// half of the flow: validating the callback and redeeming its code happen
/// in `OAuthLoginCoordinator`.
public protocol OAuthAuthorizing: Sendable {
    /// Opens `url` and returns the full callback URL the instance redirected
    /// to (e.g. `vikunja-viku://oauth-callback?code=...&state=...`).
    ///
    /// - Parameter callbackScheme: The redirect URI's scheme. The browser
    ///   session captures it directly, so it doesn't need to be registered
    ///   as an app URL scheme.
    /// - Throws: `OAuthAuthError.canceled` when the user dismisses the
    ///   session, `.presentationUnavailable` when it can't be shown.
    @MainActor
    func authorize(url: URL, callbackScheme: String) async throws -> URL

    /// Dismisses an in-flight session, if any (e.g. the presenting screen
    /// went away before the user finished).
    @MainActor
    func cancel()
}

public enum OAuthAuthError: Error, Sendable, Equatable {
    /// The user dismissed the browser session: nothing happened, so callers
    /// return to idle instead of showing an error.
    case canceled
    /// No foreground window to present from, or the system refused to start
    /// the session (e.g. Guided Access).
    case presentationUnavailable
    /// The instance is older than the OAuth authorization server (2.3.0).
    case unsupportedServer
    /// The callback's `state` doesn't belong to this attempt.
    case stateMismatch
    /// The callback carried no authorization code, or went somewhere other
    /// than the redirect URI this attempt asked for.
    case missingAuthorizationCode
    /// Vikunja rejected the code during the token exchange.
    case rejectedAuthorizationCode
}

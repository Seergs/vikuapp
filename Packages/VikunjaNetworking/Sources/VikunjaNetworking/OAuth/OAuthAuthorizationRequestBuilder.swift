import Foundation
import VikunjaCore

/// Builds the browser-facing half of Vikunja's OAuth authorization code +
/// PKCE flow. The authorization page is a route of the web frontend
/// (`<frontend>/oauth/authorize`), not of the API: it signs the user in with
/// whatever method the instance offers, then redirects to `redirectURI` with
/// `code` and `state`. Shared by the v1 and v2 auth services, since the page
/// doesn't depend on the API version.
enum OAuthAuthorizationRequestBuilder {
    static func make(frontendURL: URL, clientID: String, redirectURI: URL) throws -> OAuthAuthorizationRequest {
        let verifier = OAuthPKCE.makeCodeVerifier()
        let state = OAuthPKCE.makeState()
        let url = try authorizationURL(
            frontendURL: frontendURL,
            clientID: clientID,
            redirectURI: redirectURI,
            codeChallenge: OAuthPKCE.codeChallenge(for: verifier),
            state: state,
        )
        return OAuthAuthorizationRequest(
            authorizationURL: url,
            clientID: clientID,
            redirectURI: redirectURI,
            state: state,
            codeVerifier: verifier,
        )
    }

    /// Keeps any path the frontend is served under (`https://host/vikunja/`)
    /// and drops any query or fragment it was configured with.
    static func authorizationURL(
        frontendURL: URL,
        clientID: String,
        redirectURI: URL,
        codeChallenge: String,
        state: String,
    ) throws -> URL {
        guard var components = URLComponents(url: frontendURL, resolvingAgainstBaseURL: false) else {
            throw VikunjaError.invalidInstanceURL
        }
        let basePath = components.path.hasSuffix("/") ? components.path : components.path + "/"
        components.path = basePath + "oauth/authorize"
        components.fragment = nil
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI.absoluteString),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: OAuthPKCE.challengeMethod),
            URLQueryItem(name: "state", value: state),
        ]
        guard let url = components.url else { throw VikunjaError.invalidInstanceURL }
        return url
    }
}

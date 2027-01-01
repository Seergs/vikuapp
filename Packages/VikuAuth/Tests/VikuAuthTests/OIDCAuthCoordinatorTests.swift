import AppAuth
import Foundation
import Testing
@testable import VikuAuth
import VikunjaCore

struct OIDCAuthCoordinatorTests {
    private let provider = OIDCProvider(
        key: "authentik",
        name: "Authentik",
        authURL: URL(string: "https://auth.example.com/application/o/authorize/")!,
        clientID: "vikunja-client-id",
        scope: "openid email profile",
    )

    @Test
    func `builds an authorization request from the provider's config`() throws {
        let redirectURI = try #require(URL(string: "viku://oidc-callback"))

        let request = OIDCAuthCoordinator.makeAuthorizationRequest(provider: provider, redirectURI: redirectURI)

        #expect(request.configuration.authorizationEndpoint == provider.authURL)
        #expect(request.clientID == provider.clientID)
        #expect(request.scope == provider.scope)
        #expect(request.redirectURL == redirectURI)
        #expect(request.responseType == OIDResponseTypeCode)
    }

    @Test
    func `does not generate A pkce challenge`() throws {
        // Vikunja's callback endpoint has no `code_verifier` field and never
        // forwards one in its server-side token exchange — sending a
        // `code_challenge` the server can't answer makes a PKCE-enforcing
        // provider (e.g. PocketID) reject the exchange with a 400.
        let redirectURI = try #require(URL(string: "viku://oidc-callback"))

        let request = OIDCAuthCoordinator.makeAuthorizationRequest(provider: provider, redirectURI: redirectURI)

        #expect(request.codeVerifier == nil)
        #expect(request.codeChallenge == nil)
        #expect(request.codeChallengeMethod == nil)
    }

    @Test(arguments: [
        (OIDErrorCode.userCanceledAuthorizationFlow, OIDCAuthError.canceled),
        (.programCanceledAuthorizationFlow, .canceled),
        (.browserOpenError, .presentationUnavailable),
    ])
    func `classifies browser presentation and cancellation errors`(
        code: OIDErrorCode, expected: OIDCAuthError,
    ) {
        let error = NSError(domain: OIDGeneralErrorDomain, code: code.rawValue)
        #expect(OIDCAuthCoordinator.authError(for: error) as? OIDCAuthError == expected)
    }

    @Test
    func `preserves a transport failure reported by AppAuth`() {
        let error = NSError(
            domain: OIDGeneralErrorDomain, code: OIDErrorCode.networkError.rawValue,
            userInfo: [NSUnderlyingErrorKey: URLError(.timedOut)],
        )
        #expect((OIDCAuthCoordinator.authError(for: error) as? URLError)?.code == .timedOut)
    }

    @Test
    func `reports a missing code when AppAuth supplies no error`() {
        #expect(OIDCAuthCoordinator.authError(for: nil) as? OIDCAuthError == .missingAuthorizationCode)
    }
}

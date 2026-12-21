import AuthenticationServices
import Foundation
import Testing
@testable import VikuAuth
import VikunjaCore

struct OAuthWebAuthenticatorTests {
    @Test
    func `a dismissed session reads as canceled`() {
        let error = NSError(
            domain: ASWebAuthenticationSessionErrorDomain,
            code: ASWebAuthenticationSessionError.Code.canceledLogin.rawValue,
        )

        #expect(OAuthWebAuthenticator.authError(for: error) as? OAuthAuthError == .canceled)
    }

    @Test(arguments: [
        ASWebAuthenticationSessionError.Code.presentationContextNotProvided,
        ASWebAuthenticationSessionError.Code.presentationContextInvalid,
    ])
    func `a session that can't be shown reads as presentation unavailable`(code: ASWebAuthenticationSessionError.Code) {
        let error = NSError(domain: ASWebAuthenticationSessionErrorDomain, code: code.rawValue)

        #expect(OAuthWebAuthenticator.authError(for: error) as? OAuthAuthError == .presentationUnavailable)
    }

    @Test
    func `other failures pass through unchanged`() {
        let error = URLError(.notConnectedToInternet)

        #expect(OAuthWebAuthenticator.authError(for: error) as? URLError == error)
    }

    @Test
    func `a finished session without a callback reads as a missing code`() {
        #expect(OAuthWebAuthenticator.authError(for: nil) as? OAuthAuthError == .missingAuthorizationCode)
    }
}

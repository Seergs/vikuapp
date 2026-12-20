import AuthenticationServices
import VikunjaCore

#if canImport(UIKit)
import UIKit
#endif

/// Presents a Vikunja instance's OAuth authorization page in
/// `ASWebAuthenticationSession` and returns the callback URL.
///
/// Uses the system session directly rather than AppAuth (which
/// `OIDCAuthCoordinator` uses): Vikunja's token endpoint takes JSON, which
/// AppAuth's form-encoded exchange can't send, and the code exchange already
/// lives in `AuthServiceProtocol.loginWithOAuth`.
///
/// The session shares Safari's cookies (`prefersEphemeralWebBrowserSession`
/// stays `false`), so someone already signed in to the instance in Safari
/// gets straight through, and the instance's own "remember me" keeps working.
/// iOS asks for consent before the page opens either way.
@MainActor
public final class OAuthWebAuthenticator: NSObject, OAuthAuthorizing {
    private var session: ASWebAuthenticationSession?
    private var continuation: CheckedContinuation<URL, Error>?

    override public init() {
        super.init()
    }

    public func authorize(url: URL, callbackScheme: String) async throws -> URL {
        #if canImport(UIKit)
        // A second request replaces the first instead of leaving it hanging.
        cancel()
        guard Self.foregroundWindow() != nil else { throw OAuthAuthError.presentationUnavailable }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let session = Self.makeSession(url: url, callbackScheme: callbackScheme) { [weak self] result, error in
                    Task { @MainActor in self?.finish(callback: result, error: error) }
                }
                session.presentationContextProvider = self
                session.prefersEphemeralWebBrowserSession = false
                self.session = session
                self.continuation = continuation
                if !session.start() {
                    finish(callback: nil, error: OAuthAuthError.presentationUnavailable)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancel()
            }
        }
        #else
        throw OAuthAuthError.presentationUnavailable
        #endif
    }

    public func cancel() {
        session?.cancel()
        finish(callback: nil, error: OAuthAuthError.canceled)
    }

    private func finish(callback: URL?, error: Error?) {
        guard let continuation else { return }
        self.continuation = nil
        session = nil
        if let callback {
            continuation.resume(returning: callback)
        } else {
            continuation.resume(throwing: Self.authError(for: error))
        }
    }

    /// Maps the system session's errors onto `OAuthAuthError`, so callers can
    /// tell "the person closed the sheet" from a real failure.
    nonisolated static func authError(for error: Error?) -> Error {
        guard let error else { return OAuthAuthError.missingAuthorizationCode }
        if error is OAuthAuthError {
            return error
        }
        let nsError = error as NSError
        guard nsError.domain == ASWebAuthenticationSessionErrorDomain else { return error }
        switch ASWebAuthenticationSessionError.Code(rawValue: nsError.code) {
        case .canceledLogin:
            return OAuthAuthError.canceled
        case .presentationContextNotProvided, .presentationContextInvalid:
            return OAuthAuthError.presentationUnavailable
        default:
            return error
        }
    }

    private static func makeSession(
        url: URL,
        callbackScheme: String,
        completion: @escaping ASWebAuthenticationSession.CompletionHandler,
    ) -> ASWebAuthenticationSession {
        if #available(iOS 17.4, macOS 14.4, *) {
            ASWebAuthenticationSession(url: url, callback: .customScheme(callbackScheme), completionHandler: completion)
        } else {
            ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme, completionHandler: completion)
        }
    }

    #if canImport(UIKit)
    private static func foregroundWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .windows
            .first { $0.isKeyWindow }
    }
    #endif
}

extension OAuthWebAuthenticator: ASWebAuthenticationPresentationContextProviding {
    public nonisolated func presentationAnchor(for _: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            #if canImport(UIKit)
            Self.foregroundWindow() ?? ASPresentationAnchor()
            #else
            ASPresentationAnchor()
            #endif
        }
    }
}

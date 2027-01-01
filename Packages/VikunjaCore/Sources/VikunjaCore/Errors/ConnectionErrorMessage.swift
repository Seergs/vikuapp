import Foundation

/// Resolves connection errors from typed causes. Server bodies and diagnostics
/// remain available to their callers without becoming sign-in copy.
public enum ConnectionErrorMessage {
    public static func resolve(_ error: Error, finishingBrowserSignIn: Bool = false) -> String {
        let reason = message(for: error)
        if finishingBrowserSignIn {
            return String(localized: "Couldn't finish connecting after sign-in. \(reason)", bundle: .module)
        }
        return reason
    }

    public struct BrowserCompletion: Equatable, Sendable {
        public let title: String
        public let detail: String
    }

    static func browserCompletion(_ error: Error) -> BrowserCompletion {
        let detail: String = switch error as? VikunjaError {
        case .server(_, 403):
            String(
                localized: "Access denied. Ask your Vikunja administrator to check your permissions.",
                bundle: .module,
            )
        case let .server(_, statusCode):
            String(localized: "The server returned HTTP \(statusCode). Try again.", bundle: .module)
        default:
            message(for: error)
        }
        return BrowserCompletion(
            title: String(localized: "Couldn't finish connecting.", bundle: .module),
            detail: detail,
        )
    }

    private static func message(for error: Error) -> String {
        if let identityError = error as? ConnectionIdentityError {
            return identityError.localizedDescription
        }
        if let oauthError = error as? OAuthAuthError {
            return message(for: oauthError)
        }
        if let oidcError = error as? OIDCAuthError {
            return message(for: oidcError)
        }
        if let transportError = error as? URLError {
            return switch transportError.code {
            case .notConnectedToInternet: message(for: VikunjaError.offline)
            case .timedOut: VikunjaError.timeout.displayMessage
            default: VikunjaError.network("").displayMessage
            }
        }
        guard let error = error as? VikunjaError else { return fallback }
        switch error {
        case .offline:
            return String(localized: "You're offline. Reconnect to the internet and try again.", bundle: .module)
        case .unauthorized:
            return String(localized: "The server rejected the sign-in request. Try signing in again.", bundle: .module)
        case .server(_, 403):
            return String(
                localized: """
                The server denied access. Ask your Vikunja administrator to check your permissions, then try again.
                """,
                bundle: .module,
            )
        case let .server(_, statusCode):
            return String(
                localized: """
                Vikunja returned an error (HTTP \(statusCode)). Try again. \
                If it keeps happening, contact your server administrator.
                """,
                bundle: .module,
            )
        case .decoding:
            return String(
                localized: """
                Vikunja sent an unexpected response. Try again. \
                If it keeps happening, contact your server administrator.
                """,
                bundle: .module,
            )
        case .invalidInstanceURL, .insecureInstanceURL, .network, .timeout, .notFound,
             .unsupportedServerVersion, .totpRequired, .emailConfirmationRequired, .accountDisabled, .sessionExpired:
            return error.displayMessage
        default:
            return fallback
        }
    }

    private static func message(for error: OAuthAuthError) -> String {
        switch error {
        case .presentationUnavailable:
            String(localized: "Couldn't open your instance's sign-in page. Try again.", bundle: .module)
        case .unsupportedServer:
            String(
                localized: "This instance doesn't offer signing in through its own page. Use an API token instead.",
                bundle: .module,
            )
        case .stateMismatch, .missingAuthorizationCode:
            String(localized: "Sign-in didn't finish. Try again.", bundle: .module)
        case .rejectedAuthorizationCode:
            String(localized: "The sign-in code is invalid or has expired. Sign in again.", bundle: .module)
        case .canceled:
            fallback
        }
    }

    private static func message(for error: OIDCAuthError) -> String {
        switch error {
        case .noPresentingViewController, .presentationUnavailable, .unsupportedPlatform:
            String(localized: "Couldn't open the sign-in page. Try again.", bundle: .module)
        case .missingAuthorizationCode:
            String(
                localized: """
                Sign-in didn't finish. Ask your administrator to check the sign-in provider settings, then try again.
                """,
                bundle: .module,
            )
        case .canceled:
            fallback
        }
    }

    private static var fallback: String {
        String(localized: "Couldn't connect to Vikunja. Try again.", bundle: .module)
    }
}

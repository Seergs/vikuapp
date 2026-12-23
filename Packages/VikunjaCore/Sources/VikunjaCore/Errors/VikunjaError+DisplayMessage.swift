import Foundation

public extension VikunjaError {
    /// The canonical user-facing copy for each error case, shared by every
    /// screen that surfaces a `VikunjaError`. This is domain-level text about a
    /// domain error, so it lives here rather than being re-derived per feature.
    var displayMessage: String {
        switch self {
        case .invalidInstanceURL:
            String(localized: "That doesn't look like a valid instance address.", bundle: .module)
        case .insecureInstanceURL:
            String(localized: "That address uses an insecure http connection.", bundle: .module)
        case .offline:
            String(localized: "You're offline. Data will update when you're connected again.", bundle: .module)
        case .network:
            String(localized: "Couldn't reach that server. Check the address and your connection.", bundle: .module)
        case .timeout:
            String(localized: "The request timed out. Check your connection and try again.", bundle: .module)
        case .notFound, .decoding:
            String(localized: "That address didn't respond like a Vikunja instance.", bundle: .module)
        case .bucketFull:
            String(
                localized: "A Kanban column has reached its task limit. Free up space in the board and try again.",
                bundle: .module,
            )
        case let .bucketCapacity(column, project):
            String(
                localized: "Column “\(column)” in the “\(project)” Kanban board has reached its task limit.",
                bundle: .module,
            )
        case .unauthorized:
            String(localized: "That server rejected the request.", bundle: .module)
        case let .server(message, statusCode):
            Self.serverAvailabilityMessage(statusCode: statusCode) ?? (message.isEmpty
                ? String(localized: "The server responded with an error (\(statusCode)).", bundle: .module)
                : message)
        case let .unsupportedServerVersion(minimumRequired, _):
            String(localized: "This app needs Vikunja \(minimumRequired) or newer.", bundle: .module)
        case .totpRequired:
            String(localized: "This account needs a two-factor code.", bundle: .module)
        case .emailConfirmationRequired:
            String(
                localized: "Confirm your email address using the link Vikunja sent you, then try again.",
                bundle: .module,
            )
        case .accountDisabled:
            String(localized: "This account is disabled. Contact your Vikunja server administrator.", bundle: .module)
        case .sessionExpired:
            String(localized: "Your session expired. Sign in again to continue.", bundle: .module)
        }
    }

    /// A user-facing explanation for temporary service outages reported over HTTP.
    static func serverAvailabilityMessage(statusCode: Int) -> String? {
        switch statusCode {
        case 502, 503, 504:
            String(localized: "Vikunja is temporarily unavailable (HTTP \(statusCode)).", bundle: .module)
        default:
            nil
        }
    }
}

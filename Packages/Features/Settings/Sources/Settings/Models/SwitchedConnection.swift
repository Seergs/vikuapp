import CoreGraphics
import Foundation

/// The connection the user just switched to, with what the app target needs
/// to confirm it once the account switcher has closed.
public struct SwitchedConnection {
    public let connectionName: String
    public let userDisplayName: String
    public let avatar: CGImage?

    public var confirmationMessage: String {
        String(localized: "Switched to \(connectionName)", bundle: .module)
    }
}

import Foundation
import VikunjaCore

/// The small per-connection glyph + label shown in `ConnectionsListView`'s
/// row, so a saved connection's credential type is visible at a glance
/// without opening it.
extension InstanceAccount.AuthMethod {
    var badgeSystemImage: String {
        switch self {
        case .apiToken:
            "key.fill"
        case .password:
            "person.badge.key.fill"
        case .oidc:
            "person.badge.shield.checkmark.fill"
        case .oauth:
            "person.crop.circle.badge.checkmark"
        }
    }

    var badgeTitle: String {
        switch self {
        case .apiToken:
            String(localized: "API Token", bundle: .module)
        case .password:
            String(localized: "Username & Password", bundle: .module)
        case .oidc:
            String(localized: "Single Sign-On", bundle: .module)
        case .oauth:
            String(localized: "Instance Sign-In", bundle: .module)
        }
    }
}

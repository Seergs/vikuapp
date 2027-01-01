import Foundation
import VikunjaCore

/// On-device cache of the web address each account's server reports
/// (`VikunjaServerInfo.frontendURL`), so task links are recognized offline. A
/// plain preference, not a credential, so `UserDefaults` is the right home.
/// The address rarely changes: one successful request per launch is enough.
@MainActor
final class FrontendURLStore {
    private let defaults: UserDefaults
    private var refreshedAccounts: Set<UUID> = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(for accountID: UUID) -> String {
        "cachedFrontendURL.\(accountID.uuidString)"
    }

    fileprivate func url(for accountID: UUID) -> URL? {
        defaults.url(forKey: key(for: accountID))
    }

    fileprivate func refresh(_ accountID: UUID, from provider: CapabilityProvider) async -> URL? {
        guard !refreshedAccounts.contains(accountID), let info = try? await provider.serverInfo() else {
            return url(for: accountID)
        }
        refreshedAccounts.insert(accountID)
        defaults.set(info.frontendURL, forKey: key(for: accountID))
        return info.frontendURL
    }
}

/// `FrontendURLStore` bound to one account, for view models that only know
/// `VikunjaCore`'s `FrontendURLProviding`.
struct AccountFrontendURL: FrontendURLProviding {
    let store: FrontendURLStore
    let accountID: UUID
    let capabilityProvider: CapabilityProvider

    var cachedFrontendURL: URL? {
        store.url(for: accountID)
    }

    func refreshFrontendURL() async -> URL? {
        await store.refresh(accountID, from: capabilityProvider)
    }
}

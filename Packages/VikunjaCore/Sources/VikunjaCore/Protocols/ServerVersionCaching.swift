import Foundation

/// What `ConnectionsListViewModel` needs in order to show each account's
/// last known Vikunja server version instantly on the Connections screen,
/// before that account's own `/info` probe resolves, without knowing
/// anything about `UserDefaults`. Implemented by `ServerVersionStore` in the
/// app target and injected via `AppContainer`.
///
/// No expiry: the last successful probe's value is shown until a newer one
/// replaces it, the same "last known good value, refreshed in background"
/// shape as `DefaultProjectCaching`/`AccountTimezoneCaching`.
@MainActor
public protocol ServerVersionCaching: Sendable {
    func cachedVersion(forAccountID accountID: InstanceAccount.ID) -> String?
    func setCachedVersion(_ version: String?, forAccountID accountID: InstanceAccount.ID)
}

/// One account's entry in a `ServerVersionCaching`, for a `CapabilityProvider`
/// that keeps answering when the server can't be reached.
public struct ServerVersionMemory: Sendable {
    public let load: @Sendable () async -> String?
    public let save: @Sendable (String) async -> Void

    public init(
        load: @escaping @Sendable () async -> String?, save: @escaping @Sendable (String) async -> Void,
    ) {
        self.load = load
        self.save = save
    }

    public init(cache: ServerVersionCaching, accountID: InstanceAccount.ID) {
        self.init(
            load: { await cache.cachedVersion(forAccountID: accountID) },
            save: { await cache.setCachedVersion($0, forAccountID: accountID) },
        )
    }
}

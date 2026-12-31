import CoreGraphics
import Foundation
import Observation
import SwiftUI
import VikunjaCore
import VikuUI

/// Drives the "Connections" screen: lists every saved instance and lets the
/// user switch which one is active. Deleting a connection happens from
/// within its own edit screen (`ConnectionFormViewModel.deleteConnection`),
/// not from this list.
@MainActor
@Observable
public final class ConnectionsListViewModel {
    public private(set) var accounts: [InstanceAccount] = []
    public private(set) var activeAccountID: InstanceAccount.ID?
    private(set) var profileNames: [InstanceAccount.ID: String] = [:]
    private(set) var avatars: [InstanceAccount.ID: CGImage] = [:]
    private(set) var isSwitching = false
    public private(set) var loadState: ScreenLoadState<Void> = .idle
    /// The Vikunja server version reported by each account's own `/info`,
    /// keyed by account id. Seeded synchronously from `serverVersionCache`
    /// in `load()` (so an account's last known version renders immediately,
    /// alongside its name/host, with no pop-in), then refreshed in the
    /// background by `loadServerVersions()`. Best-effort: a missing entry
    /// just means neither the cache nor the probe has a value yet (or the
    /// probe failed) rather than a load-blocking error, since knowing which
    /// account is active/editable doesn't depend on it.
    public private(set) var serverVersions: [InstanceAccount.ID: String] = [:]

    public var isLoading: Bool {
        loadState == .loading
    }

    private let accountStore: AccountStoreProtocol
    private let clientFactory: InstanceClientFactoryProtocol
    private let serverVersionCache: ServerVersionCaching
    private let toastPresenter: ToastPresenting
    private let hapticPresenter: HapticFeedbackPresenting
    private let profileSource: (InstanceAccount) -> (AccountDisplayNameCaching, UserRepositoryProtocol)?
    private let avatarSource: (InstanceAccount) -> (AccountAvatarCaching, UserAvatarRepositoryProtocol)?
    /// Fired after `setActive` may have changed which account is active, so
    /// the app target can rebuild the main tab shell against the new one
    /// and confirm the switch.
    private let onActiveAccountChanged: (SwitchedConnection) -> Void

    public init(
        accountStore: AccountStoreProtocol,
        clientFactory: InstanceClientFactoryProtocol,
        serverVersionCache: ServerVersionCaching,
        toastPresenter: ToastPresenting,
        hapticPresenter: HapticFeedbackPresenting = NoopHapticFeedback(),
        profileSource: @escaping (InstanceAccount) -> (AccountDisplayNameCaching, UserRepositoryProtocol)? = { _ in nil },
        avatarSource: @escaping (InstanceAccount) -> (AccountAvatarCaching, UserAvatarRepositoryProtocol)? = { _ in nil },
        onActiveAccountChanged: @escaping (SwitchedConnection) -> Void,
    ) {
        self.accountStore = accountStore
        self.clientFactory = clientFactory
        self.serverVersionCache = serverVersionCache
        self.toastPresenter = toastPresenter
        self.hapticPresenter = hapticPresenter
        self.profileSource = profileSource
        self.avatarSource = avatarSource
        self.onActiveAccountChanged = onActiveAccountChanged
    }

    public func load() async {
        if loadState != .loaded {
            loadState = .loading
        }
        do {
            var accounts = try await accountStore.fetchAccounts()
            let activeID = try await accountStore.activeAccount()?.id
            try Task.checkCancellation()
            if let index = accounts.firstIndex(where: { $0.id == activeID }), index > 0 {
                let active = accounts.remove(at: index)
                accounts.insert(active, at: 0)
            }
            self.accounts = accounts
            activeAccountID = activeID
            for account in accounts {
                if let cached = serverVersionCache.cachedVersion(forAccountID: account.id) {
                    serverVersions[account.id] = cached
                }
            }
            loadState = .loaded
            async let versions: Void = loadServerVersions()
            await loadProfiles(for: accounts)
            await versions
        } catch is CancellationError {
            return
        } catch let error as VikunjaError {
            loadState = .failure(error.displayMessage)
        } catch {
            loadState = .failure(error.localizedDescription)
        }
    }

    /// Probes every account's `/info` concurrently for its server version.
    /// Best-effort: an account whose probe fails (offline instance, bad
    /// URL) simply keeps whatever was already in `serverVersions` (the
    /// cached value, or nothing) rather than failing the whole screen. A
    /// successful probe writes through to `serverVersionCache` too, so the
    /// next time this screen loads it already has the latest known value.
    private func loadServerVersions() async {
        let accounts = accounts
        await withTaskGroup(of: (InstanceAccount.ID, String?).self) { group in
            for account in accounts {
                group.addTask { [clientFactory] in
                    let info = try? await clientFactory.makeCapabilityProvider(baseURL: account.baseURL).serverInfo()
                    return (account.id, info?.version)
                }
            }
            for await (accountID, version) in group {
                guard let version else { continue }
                let isFirstReveal = serverVersions[accountID] == nil
                serverVersionCache.setCachedVersion(version, forAccountID: accountID)
                if isFirstReveal {
                    withAnimation(.easeOut(duration: 0.2)) {
                        serverVersions[accountID] = version
                    }
                } else {
                    serverVersions[accountID] = version
                }
            }
        }
    }

    private func loadProfiles(for accounts: [InstanceAccount]) async {
        await withTaskGroup(of: Void.self) { group in
            for account in accounts {
                group.addTask { await self.loadProfile(for: account) }
            }
        }
    }

    private func loadProfile(for account: InstanceAccount) async {
        let profile = profileSource(account)
        let avatar = avatarSource(account).map { cache, repository in
            AccountAvatarLoader(repository: repository, cache: cache)
        }
        profileNames[account.id] = profile?.0.cachedDisplayName()
        await avatar?.loadCachedImage()
        guard !Task.isCancelled else { return }
        avatars[account.id] = avatar?.image
        guard !account.needsReauthentication else { return }

        var username = account.username
        if let (cache, repository) = profile, let user = try? await repository.fetchCurrentUser(), !Task.isCancelled {
            username = user.username
            let name = user.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = name.flatMap { $0.isEmpty ? nil : $0 } ?? user.username
            profileNames[account.id] = displayName
            if displayName != cache.cachedDisplayName() {
                cache.setCachedDisplayName(displayName)
            }
        }
        await avatar?.refresh(username: username)
        guard !Task.isCancelled else { return }
        avatars[account.id] = avatar?.image
    }

    public func setActive(_ account: InstanceAccount) async {
        await setActive(account, presentSelection: { select in select() })
    }

    func setActive(
        _ account: InstanceAccount,
        presentSelection: (@MainActor () -> Void) async -> Void,
    ) async {
        guard !isSwitching, account.id != activeAccountID else { return }
        isSwitching = true
        defer { isSwitching = false }
        do {
            try await accountStore.setActiveAccount(id: account.id)
            await presentSelection {
                activeAccountID = account.id
                hapticPresenter.play(.success)
            }
            onActiveAccountChanged(SwitchedConnection(
                connectionName: account.displayName,
                userDisplayName: profileNames[account.id] ?? account.username ?? account.displayName,
                avatar: avatars[account.id],
            ))
        } catch let error as VikunjaError {
            toastPresenter.show(error.displayMessage, style: .error)
        } catch {
            toastPresenter.show(error.localizedDescription, style: .error)
        }
    }
}

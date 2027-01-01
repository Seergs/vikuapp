import Foundation
import ImageIO
import Observation
import VikunjaCore

/// Drives the "add/edit connection" screen (`ConnectionFormMode.create` or
/// `.edit`). The fields, validation, and the probe/OIDC/password/save flows
/// all live in `VikunjaCore`'s `ConnectionEditorCore`, shared with
/// `Onboarding`'s `InstanceSetupViewModel`. This adds only what's specific to
/// managing an existing set of connections: `mode` (and the `isEditing`/
/// `currentMethod` it drives), prefilling an existing token, deleting a
/// connection, and a toast + active-account notification after every save.
///
/// Name-only edits are local; reauthentication verifies the existing fixed identity.
@MainActor
@Observable
public final class ConnectionFormViewModel {
    public let mode: ConnectionFormMode
    public var isReauthenticating = false
    private var didFinishSavePresentation = false

    public var showsCredentials: Bool {
        !isEditing || isReauthenticating
    }

    enum ReauthenticationPresentation: Equatable {
        case password
        case apiToken
        case providers([OIDCProvider])
    }

    enum AlternativeSignInMethod: Equatable, Identifiable {
        case password
        case apiToken
        case oidc(OIDCProvider)

        var id: String {
            switch self {
            case .password: "password"
            case .apiToken: "apiToken"
            case let .oidc(provider): "oidc:\(provider.key)"
            }
        }
    }

    private(set) var alternativeSignInMethods: [AlternativeSignInMethod] = []
    let editingAccount: InstanceAccount?
    private var verifiedUserID: Int?
    private var serverSupportsOAuth: Bool?
    private(set) var needsReauthentication = false

    private var canUseVikunjaSignIn: Bool {
        guard let method = currentMethod else { return false }
        return method == .oauth || (method != .apiToken && verifiedUserID != nil)
    }

    var prefersVikunjaSignIn: Bool {
        currentMethod == .oauth || (canUseVikunjaSignIn && serverSupportsOAuth == true)
    }

    var showsLegacyProviderName: Bool {
        currentMethod == .oidc && !prefersVikunjaSignIn && (serverSupportsOAuth != nil || !canUseVikunjaSignIn)
    }

    private(set) var accountProfileName: String?
    var accountDisplayName: String? {
        accountProfileName ?? accountUsername
    }

    private(set) var savedName: String?
    private(set) var nameSaveError: String?
    private var nameDebounceTask: Task<Void, Never>?
    private var nameSaveTask: Task<Void, Never>?
    private var isAutosavingName = false
    private var didDeleteConnection = false
    private(set) var accountUsername: String?
    private(set) var serverVersion: String?
    private(set) var maskedAPIToken: String?
    private(set) var reauthenticationError: String?
    var browserCompletionFailure: ConnectionErrorMessage.BrowserCompletion? {
        guard reauthenticationError != nil else { return nil }
        return core.browserCompletionFailure
    }

    var accountAvatar: CGImage? {
        avatarLoader.image
    }

    private let avatarLoader: AccountAvatarLoader
    private let clientFactory: InstanceClientFactoryProtocol
    private let userRepository: UserRepositoryProtocol?
    private let displayNameCache: AccountDisplayNameCaching?
    private let serverVersionCache: ServerVersionCaching?
    private let core: ConnectionEditorCore
    private let accountStore: AccountStoreProtocol
    private let notificationSettingsStore: NotificationSettingsStore
    /// Deletes `account`'s webhooks and unregisters it from the push relay.
    /// Lives in the composition root, not here: resolving a working
    /// credential for a password/OIDC account needs `PasswordSessionRefresher`
    /// (`VikunjaNetworking`), which Features may never import — only
    /// `AppContainer` is allowed to know about it. Called unconditionally;
    /// it's this closure's own job to no-op when notifications aren't
    /// enabled for the account.
    private let teardownNotifications: (InstanceAccount) async -> Void
    private let toastPresenter: ToastPresenting
    /// Fired after a save/delete that may have changed which account is
    /// active or renamed its metadata. The app preserves navigation on renames
    /// and rebuilds the shell for an account or credential change. See
    /// `ConnectionsListViewModel`'s copy of the same reasoning.
    private let onActiveAccountChanged: () -> Void

    public init(
        mode: ConnectionFormMode,
        accountStore: AccountStoreProtocol,
        clientFactory: InstanceClientFactoryProtocol,
        notificationSettingsStore: NotificationSettingsStore,
        teardownNotifications: @escaping (InstanceAccount) async -> Void,
        toastPresenter: ToastPresenting,
        oidcAuthenticator: OIDCAuthenticating,
        oidcRedirectURI: URL,
        oauthClient: OAuthClientConfiguration? = nil,
        userRepository: UserRepositoryProtocol? = nil,
        displayNameCache: AccountDisplayNameCaching? = nil,
        avatarRepository: UserAvatarRepositoryProtocol? = nil,
        avatarCache: AccountAvatarCaching? = nil,
        serverVersionCache: ServerVersionCaching? = nil,
        onActiveAccountChanged: @escaping () -> Void,
        onCredentialsStored: @escaping (InstanceAccount) async -> Void = { _ in },
    ) {
        self.mode = mode
        self.accountStore = accountStore
        self.clientFactory = clientFactory
        self.userRepository = userRepository
        self.displayNameCache = displayNameCache
        self.serverVersionCache = serverVersionCache
        self.avatarLoader = AccountAvatarLoader(repository: avatarRepository, cache: avatarCache)
        self.notificationSettingsStore = notificationSettingsStore
        self.teardownNotifications = teardownNotifications
        self.toastPresenter = toastPresenter
        self.onActiveAccountChanged = onActiveAccountChanged

        let editingAccount: InstanceAccount? = if case let .edit(account) = mode {
            account
        } else {
            nil
        }
        self.editingAccount = editingAccount
        self.verifiedUserID = editingAccount?.userID
        self.needsReauthentication = editingAccount?.needsReauthentication ?? false
        let storedUsername = Self.profileText(editingAccount?.username)
        self.accountUsername = storedUsername
        let cachedName = displayNameCache?.cachedDisplayName()
        self.accountProfileName = cachedName == storedUsername ? nil : cachedName
        self.savedName = editingAccount?.displayName
        self.serverVersion = editingAccount.flatMap { serverVersionCache?.cachedVersion(forAccountID: $0.id) }
        self.core = ConnectionEditorCore(
            editingAccount: editingAccount,
            accountStore: accountStore,
            clientFactory: clientFactory,
            oidcAuthenticator: oidcAuthenticator,
            oidcRedirectURI: oidcRedirectURI,
            oauthClient: oauthClient,
        )
        core.onStored = { [weak self] account in
            guard let self, !isAutosavingName else { return }
            // Register recovery before navigation mounts screens. The callback
            // schedules shared work without waiting for the network download.
            if isEditing, core.didReplaceCredentials {
                await onCredentialsStored(account)
            }
            toastPresenter.show(
                isEditing
                    ? String(localized: "Connection updated", bundle: .module)
                    : String(localized: "Connection added", bundle: .module),
                style: .success,
            )
        }
    }

    /// The view calls this after its minimum spinner visibility, without delaying storage or sync.
    public func finishSavePresentation() {
        guard core.savedAccount != nil, !didFinishSavePresentation else { return }
        didFinishSavePresentation = true
        onActiveAccountChanged()
    }

    public var displayName: String {
        get { core.displayName }
        set { core.displayName = newValue }
    }

    var draftName: String? {
        Self.profileText(displayName)
    }

    func scheduleNameSave(onSaved: @escaping () -> Void) {
        nameDebounceTask?.cancel()
        nameSaveError = nil
        nameDebounceTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            self?.flushNameSave(onSaved: onSaved)
        }
    }

    /// Cancel only the timer. An in-flight write finishes before any newer name is saved.
    @discardableResult
    func flushNameSave(onSaved: @escaping () -> Void) -> Task<Void, Never>? {
        nameDebounceTask?.cancel()
        nameDebounceTask = nil
        guard isEditing, !isReauthenticating, !isDeleting, !didDeleteConnection, let name = draftName else {
            return nil
        }
        let previous = nameSaveTask
        let task = Task {
            await previous?.value
            guard !isDeleting, name == draftName, name != savedName else { return }
            isAutosavingName = true
            defer { isAutosavingName = false }
            await core.saveName(name)
            switch core.phase {
            case .success:
                savedName = name
                nameSaveError = nil
                onActiveAccountChanged()
                onSaved()
            case let .failure(message):
                if name == draftName {
                    nameSaveError = message
                }
            default:
                break
            }
        }
        nameSaveTask = task
        return task
    }

    func finishNameEditing(onSaved: @escaping () -> Void) {
        guard let save = flushNameSave(onSaved: onSaved) else { return }
        Task {
            await save.value
            if let nameSaveError {
                toastPresenter.show(nameSaveError, style: .error)
            }
        }
    }

    public var urlText: String {
        get { core.urlText }
        set { core.urlText = newValue }
    }

    public var apiToken: String {
        get { core.apiToken }
        set { core.apiToken = newValue }
    }

    public var credentialMode: InstanceAccount.AuthMethod {
        get { core.credentialMode }
        set { core.credentialMode = newValue }
    }

    public var username: String {
        get { core.username }
        set { core.username = newValue }
    }

    public var password: String {
        get { core.password }
        set { core.password = newValue }
    }

    public var totpPasscode: String {
        get { core.totpPasscode }
        set { core.totpPasscode = newValue }
    }

    public var allowInsecureConnection: Bool {
        get { core.allowInsecureConnection }
        set { core.allowInsecureConnection = newValue }
    }

    public var validationState: ConnectionEditorPhase {
        core.phase
    }

    public var savedAccount: InstanceAccount? {
        core.savedAccount
    }

    var completedSignIn: InstanceAccount? {
        core.didReplaceCredentials ? core.savedAccount : nil
    }

    /// Whether to show the instance sign-in as the main way in. When `true`,
    /// `offersPassword` and `offeredOIDCProviders` are off and the API token
    /// is the only alternative.
    public var offersOAuth: Bool {
        core.offersOAuth
    }

    public var offersPassword: Bool {
        core.offersPassword
    }

    public var offeredOIDCProviders: [OIDCProvider] {
        core.offeredOIDCProviders
    }

    public var canSignInWithOAuth: Bool {
        core.canSignInWithOAuth
    }

    public var awaitingTOTP: Bool {
        core.awaitingTOTP
    }

    var rejectedTOTP: Bool {
        core.rejectedTOTP
    }

    public var isSaving: Bool {
        core.isSaving
    }

    /// Set while `deleteConnection()` is running — the webhook/relay
    /// teardown is a few real network round trips, so the toast can take a
    /// moment to appear and the screen would otherwise look stuck.
    public private(set) var isDeleting = false

    /// Whether the connection being edited is the only one saved, so removing
    /// it leads back to onboarding. Resolved by `prepareDeletion()`.
    public private(set) var isLastConnection = false

    public var canSave: Bool {
        if isEditing, !isReauthenticating {
            return !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSaving
        }
        return core.canSave
    }

    public var canTestConnection: Bool {
        core.canTestConnection
    }

    public var urlUsesInsecureScheme: Bool {
        core.urlUsesInsecureScheme
    }

    public var canSignInWithOIDC: Bool {
        core.canSignInWithOIDC
    }

    public var isEditing: Bool {
        if case .edit = mode {
            true
        } else {
            false
        }
    }

    /// The auth method the saved connection currently uses — `nil` in
    /// `.create` mode. Drives the "Current" tag on the matching accordion card
    /// so the user can see which method is stored before changing it.
    public var currentMethod: InstanceAccount.AuthMethod? {
        if case let .edit(account) = mode {
            account.authMethod
        } else {
            nil
        }
    }

    /// Reads the current session status and the masked API token preview. Separate from `init`
    /// since reading it is async (Keychain) — the form renders immediately
    /// with name/URL already populated. The replacement token field stays empty.
    public func load() async {
        guard let account = editingAccount else { return }
        await refreshSavedIdentity()
        guard account.authMethod == .apiToken else { return }
        let token = try? await accountStore.token(forAccountID: account.id)
        if let token, token.count > 6 {
            maskedAPIToken = "\(token.prefix(2))…\(token.suffix(4))"
        }
    }

    func beginReauthentication(onNameSaved: @escaping () -> Void) async {
        guard let editingAccount else { return }
        await flushNameSave(onSaved: onNameSaved)?.value
        await refreshSavedIdentity()
        guard !Task.isCancelled else { return }
        if draftName == nil {
            displayName = savedName ?? editingAccount.displayName
        }
        core.clearAuthenticationAttempt()
        core.credentialMode = editingAccount.authMethod
        core.username = accountUsername ?? editingAccount.username ?? ""
        reauthenticationError = nil
        isReauthenticating = true
    }

    func cancelReauthentication() {
        guard !isSaving else { return }
        core.clearAuthenticationAttempt()
        reauthenticationError = nil
        isReauthenticating = false
    }

    func finishBrowserReauthentication() {
        if case let .failure(message) = core.phase {
            reauthenticationError = message
        }
        isReauthenticating = false
    }

    func preferredReauthentication() async -> ReauthenticationPresentation? {
        guard let account = editingAccount, isReauthenticating else { return nil }
        if account.authMethod == .apiToken {
            return .apiToken
        }
        if account.authMethod == .password, !canUseVikunjaSignIn {
            return .password
        }

        do {
            let (info, supportsOAuth) = try await probeSignInMethods(for: account)

            if account.authMethod == .oauth || (canUseVikunjaSignIn && supportsOAuth) {
                core.applyProbe(info, supportsOAuth: supportsOAuth)
                guard core.canSignInWithOAuth else {
                    reauthenticationError = String(localized: "Vikunja sign-in is unavailable.", bundle: .module)
                    return nil
                }
                await core.signInWithOAuth()
                return nil
            }

            if account.authMethod == .password {
                return .password
            }
            return await signInWithLegacyProvider(info.oidcProviders)
        } catch is CancellationError {
            return nil
        } catch {
            reauthenticationError = ConnectionErrorMessage.resolve(error)
            return nil
        }
    }

    func reauthenticate(using alternative: AlternativeSignInMethod) async -> ReauthenticationPresentation? {
        guard let account = editingAccount, isReauthenticating else { return nil }

        do {
            _ = try await probeSignInMethods(for: account)
            guard let refreshedMethod = alternativeSignInMethods.first(where: { $0.id == alternative.id }) else {
                reauthenticationError = String(
                    localized: "This sign-in method is no longer available.",
                    bundle: .module,
                )
                return nil
            }

            switch refreshedMethod {
            case .password:
                core.credentialMode = .password
                return .password
            case .apiToken:
                core.credentialMode = .apiToken
                return .apiToken
            case let .oidc(provider):
                await signInWithOIDC(provider)
                return nil
            }
        } catch is CancellationError {
            return nil
        } catch {
            reauthenticationError = ConnectionErrorMessage.resolve(error)
            return nil
        }
    }

    private func probeSignInMethods(for account: InstanceAccount) async throws -> (VikunjaServerInfo, Bool) {
        let capabilities = clientFactory.makeCapabilityProvider(baseURL: account.baseURL)
        let info = try await capabilities.probeServerInfo()
        let supportsOAuth = await capabilities.supports(.oauthServer, in: info)
        let supportsPassword = !supportsOAuth ? await capabilities.supports(.localAuth, in: info) : false
        try Task.checkCancellation()

        serverSupportsOAuth = supportsOAuth
        alternativeSignInMethods = supportsOAuth ? [] : legacyAlternatives(
            for: account, supportsPassword: supportsPassword, providers: info.oidcProviders,
        )
        return (info, supportsOAuth)
    }

    private func legacyAlternatives(
        for account: InstanceAccount,
        supportsPassword: Bool,
        providers: [OIDCProvider],
    ) -> [AlternativeSignInMethod] {
        var methods: [AlternativeSignInMethod] = []
        if supportsPassword, account.authMethod != .password {
            methods.append(.password)
        }
        if account.authMethod != .apiToken {
            methods.append(.apiToken)
        }

        if account.authMethod == .oidc {
            // Without a recorded provider, the primary action already offers the available providers.
            if let savedProvider = account.signInProvider {
                methods += providers.filter { $0.key != savedProvider.key }.map(AlternativeSignInMethod.oidc)
            }
        } else {
            methods += providers.map(AlternativeSignInMethod.oidc)
        }
        return methods
    }

    private func signInWithLegacyProvider(_ providers: [OIDCProvider]) async -> ReauthenticationPresentation? {
        guard !providers.isEmpty else {
            reauthenticationError = String(localized: "No sign-in providers are available.", bundle: .module)
            return nil
        }

        let storedProvider = editingAccount?.signInProvider
        if let provider = providers.first(where: { $0.key == storedProvider?.key }) {
            await signInWithOIDC(provider)
        } else if storedProvider == nil, providers.count == 1, let provider = providers.first {
            await signInWithOIDC(provider)
        } else {
            return .providers(providers)
        }
        return nil
    }

    private func refreshSavedIdentity() async {
        guard let editingAccount else { return }
        do {
            guard let current = try await accountStore.fetchAccounts().first(where: { $0.id == editingAccount.id }),
                  !Task.isCancelled else { return }
            try editingAccount.validateIdentity(of: current)
            verifiedUserID = current.userID
            needsReauthentication = needsReauthentication || current.needsReauthentication
        } catch {
            // Keep the last known status if the local store cannot be read.
        }
    }

    func loadConnectionSummary() async {
        guard let editingAccount else { return }
        async let version: Void = loadServerVersion(for: editingAccount)
        await avatarLoader.loadCachedImage()
        do {
            if let user = try await userRepository?.fetchCurrentUser(),
               !Task.isCancelled, verifiedUserID == nil || user.id == verifiedUserID {
                accountUsername = Self.profileText(user.username)
                accountProfileName = Self.profileText(user.name)
                if accountDisplayName != displayNameCache?.cachedDisplayName() {
                    displayNameCache?.setCachedDisplayName(accountDisplayName)
                }
            }
        } catch VikunjaError.sessionExpired {
            needsReauthentication = true
        } catch {
            // Keep the cached profile when the server is unavailable.
        }
        await avatarLoader.refresh(username: accountUsername)
        await version
    }

    private static func profileText(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private func loadServerVersion(for account: InstanceAccount) async {
        // Keep cached metadata visible while checking which sign-in to offer.
        if let cached = serverVersionCache?.cachedVersion(forAccountID: account.id) {
            serverVersion = cached
        }
        guard let (info, _) = try? await probeSignInMethods(for: account), !Task.isCancelled else { return }
        serverVersion = info.version
        serverVersionCache?.setCachedVersion(info.version, forAccountID: account.id)
    }

    public func checkLocalAuthAvailability() async {
        guard showsCredentials else { return }
        await core.checkLocalAuthAvailability()
    }

    public func testConnection() async {
        await core.testConnection()
    }

    public func signInWithOIDC(_ provider: OIDCProvider) async {
        guard showsCredentials else { return }
        await core.signInWithOIDC(provider)
    }

    public func signInWithOAuth() async {
        guard showsCredentials else { return }
        await core.signInWithOAuth()
    }

    public func save() async {
        if isEditing, !isReauthenticating {
            await core.saveName()
        } else {
            await core.save()
        }
    }

    /// Whether notifications are currently enabled for the connection being
    /// edited — `false` outside `.edit` mode. Drives the extra line in the
    /// delete confirmation dialog warning that removing the connection also
    /// turns off its notifications.
    public var notificationsEnabledForThisConnection: Bool {
        guard case let .edit(account) = mode else { return false }
        return notificationSettingsStore.settings(for: account.id).isEnabled
    }

    /// Finds out what removing this connection means before asking to confirm it.
    public func prepareDeletion() async {
        guard let accounts = try? await accountStore.fetchAccounts() else { return }
        isLastConnection = accounts.count == 1
    }

    /// Deletes the connection being edited. No-op outside `.edit` mode.
    /// Removing the last one leaves no active account, which the app target
    /// answers by going back to onboarding.
    @discardableResult
    public func deleteConnection() async -> Bool {
        guard case let .edit(account) = mode else { return false }
        isDeleting = true
        defer { isDeleting = false }
        nameDebounceTask?.cancel()
        await nameSaveTask?.value
        do {
            let activeID = try await accountStore.activeAccount()?.id
            // Tear down notifications before removing the account — the
            // credential needed to delete the webhook server-side goes away
            // with it, so this is the last chance to do it cleanly.
            await teardownNotifications(account)
            try await accountStore.removeAccount(id: account.id)
            didDeleteConnection = true
            toastPresenter.show(String(localized: "Connection removed", bundle: .module), style: .success)
            if activeID == account.id {
                onActiveAccountChanged()
            }
            return true
        } catch let error as VikunjaError {
            toastPresenter.show(error.displayMessage, style: .error)
            return false
        } catch {
            toastPresenter.show(error.localizedDescription, style: .error)
            return false
        }
    }
}

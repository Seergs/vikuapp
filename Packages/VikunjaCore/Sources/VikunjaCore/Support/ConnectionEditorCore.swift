import Foundation
import Observation

/// The lifecycle state of a connection editor's probe/save.
public enum ConnectionEditorPhase: Equatable, Sendable {
    case idle
    case validating
    case success
    case failure(String)
}

/// Drives the "add/edit a connection" form shared by `Features/Onboarding`
/// (first-run, no accounts yet) and `Features/Settings` (add, edit, or delete
/// an account). Both features can't depend on each other, so the fields,
/// validation, the sign-in options to offer, and the probe/OAuth/OIDC/
/// password/save flows live here, next to
/// `PasswordLoginCoordinator`, and each feature's view model is a thin wrapper
/// that adds only what's specific to it (Onboarding: reload the saved-account
/// list; Settings: `mode`, delete, toast + active-account notification).
///
/// Whether the save adds a new account or updates an existing one is decided
/// by `editingAccount`: `nil` adds, non-`nil` updates that account in place.
/// Post-save side effects a wrapper needs go in `onStored`.
///
/// Which sign-in options a form shows is decided here (`offersOAuth`,
/// `offersPassword`, `offeredOIDCProviders`), not in the views, so a form can
/// be redesigned without re-implementing that policy.
@MainActor
@Observable
public final class ConnectionEditorCore {
    public var displayName: String = ""
    public var urlText: String = ""
    public var apiToken: String = ""
    public var credentialMode: InstanceAccount.AuthMethod = .apiToken
    public var username: String = ""
    public var password: String = ""
    public var totpPasscode: String = ""
    /// Opt-in to an `http://` instance address. Off by default — HTTPS is
    /// required unless the user explicitly turns this on for a local or
    /// trusted-network instance, and the view shows an "insecure connection"
    /// warning while it's on.
    public var allowInsecureConnection: Bool = false

    public private(set) var phase: ConnectionEditorPhase = .idle
    /// The account `save()`/`signInWithOIDC(_:)` most recently persisted —
    /// distinct from `phase == .success`, which `testConnection()` also
    /// reports on a successful probe. Drives post-save navigation.
    public private(set) var savedAccount: InstanceAccount?
    public private(set) var savedUser: User?
    public private(set) var rejectedPassword = false
    public private(set) var rejectedTOTP = false
    /// The token was rejected by the authenticated user lookup, not by the initial server probe.
    public private(set) var rejectedAPIToken = false
    public private(set) var didReplaceCredentials = false
    /// Whether the probed server reports local (username/password) login as
    /// enabled — known only after a probe has resolved (see
    /// `checkLocalAuthAvailability()`, called automatically as the user types
    /// the address); defaults to `false` so the password option starts
    /// disabled rather than hidden.
    public private(set) var localAuthAvailable = false
    /// OIDC providers the probed server has configured — known only after a
    /// probe has resolved, same timing as `localAuthAvailable`. Empty hides
    /// the "or continue with…" section entirely rather than showing it
    /// disabled, since unlike password there's no single toggle to disable.
    public private(set) var oidcProviders: [OIDCProvider] = []
    /// Whether the probed server has its own OAuth sign-in page (2.3.0+) —
    /// known only after a probe has resolved, same timing as
    /// `localAuthAvailable`. A raw server fact: whether the form offers it is
    /// `offersOAuth`.
    public private(set) var oauthAvailable = false
    /// Whether the latest `signInWithOAuth()` got past the instance's page.
    /// While `isSaving`, the connection is being finished; after a failure,
    /// it tells "signed in, but couldn't finish" from "never signed in".
    public private(set) var returnedFromOAuth = false
    /// Set when a password login was rejected pending a TOTP code — the view
    /// reveals a code field and the save retries with it filled in.
    public private(set) var awaitingTOTP = false

    /// The account being edited, or `nil` when adding a new one.
    public let editingAccount: InstanceAccount?

    /// Runs after a save persists an account, on the main actor. The wrapper
    /// does its own post-save work here (reset the form, reload the account
    /// list, show a toast, tell the app the active account may have changed).
    public var onStored: ((InstanceAccount) async -> Void)?

    private let accountStore: AccountStoreProtocol
    private let clientFactory: InstanceClientFactoryProtocol
    private let oidcAuthenticator: OIDCAuthenticating
    private let oidcRedirectURI: URL
    private let oauthClient: OAuthClientConfiguration?

    /// - Parameter oauthClient: Enables signing in through the instance's
    ///   own sign-in page. `nil` never offers it, whatever the server
    ///   supports.
    public init(
        editingAccount: InstanceAccount?,
        accountStore: AccountStoreProtocol,
        clientFactory: InstanceClientFactoryProtocol,
        oidcAuthenticator: OIDCAuthenticating,
        oidcRedirectURI: URL,
        oauthClient: OAuthClientConfiguration? = nil,
    ) {
        self.editingAccount = editingAccount
        self.accountStore = accountStore
        self.clientFactory = clientFactory
        self.oidcAuthenticator = oidcAuthenticator
        self.oidcRedirectURI = oidcRedirectURI
        self.oauthClient = oauthClient

        if let editingAccount {
            self.displayName = editingAccount.displayName
            self.urlText = editingAccount.baseURL.absoluteString
            // The instance's sign-in page is its own action, not a
            // credential the form edits, so it has no `credentialMode`.
            self.credentialMode = editingAccount.authMethod == .oauth ? .apiToken : editingAccount.authMethod
            self.username = editingAccount.username ?? ""
            self.allowInsecureConnection = editingAccount.baseURL.scheme?.lowercased() == "http"
        }
    }

    public var isSaving: Bool {
        phase == .validating
    }

    public var canSave: Bool {
        guard !trimmedDisplayName.isEmpty, !trimmedURLText.isEmpty, !isSaving else { return false }
        switch credentialMode {
        case .apiToken:
            return !trimmedToken.isEmpty
        case .password:
            return awaitingTOTP ? !trimmedTOTP.isEmpty : (!trimmedUsername.isEmpty && !trimmedPassword.isEmpty)
        case .oidc:
            // `credentialMode` is `.oidc` only while that card is expanded;
            // OIDC sign-in is its own action (`signInWithOIDC`), and the view
            // hides the save button entirely in this case.
            return false
        case .oauth:
            // Never a `credentialMode` (see `init`); `signInWithOAuth()`
            // is its own action.
            return false
        }
    }

    public var canTestConnection: Bool {
        !trimmedURLText.isEmpty && !isSaving
    }

    /// Whether the address as typed explicitly uses an `http://` scheme — the
    /// only case where the "Allow insecure connection" toggle is relevant (a
    /// bare domain or `https://` always resolves to HTTPS). The view reveals
    /// the toggle only while this is true.
    public var urlUsesInsecureScheme: Bool {
        trimmedURLText.lowercased().hasPrefix("http://")
    }

    /// Whether a provider button in `oidcProviders` should be enabled —
    /// mirrors `canSave`'s name/address gating, minus the credential fields
    /// which OIDC sign-in doesn't use.
    public var canSignInWithOIDC: Bool {
        !trimmedDisplayName.isEmpty && !trimmedURLText.isEmpty && !isSaving
    }

    /// Whether the form offers the instance's own sign-in page. When it
    /// does, that page is the main way to sign in and replaces username &
    /// password and OIDC (`offersPassword`, `offeredOIDCProviders`): the page
    /// itself offers those, plus two-factor and anything else the instance
    /// has configured, so repeating them in the app would only add choices.
    /// An API token stays available either way.
    public var offersOAuth: Bool {
        oauthAvailable && oauthClient != nil
    }

    /// Whether the form offers username & password sign-in.
    public var offersPassword: Bool {
        localAuthAvailable && !offersOAuth
    }

    /// The OIDC providers the form offers a button for.
    public var offeredOIDCProviders: [OIDCProvider] {
        offersOAuth ? [] : oidcProviders
    }

    /// Whether the instance sign-in can start — mirrors
    /// `canSignInWithOIDC`.
    public var canSignInWithOAuth: Bool {
        offersOAuth && canSignInWithOIDC
    }

    /// Records what a probe the caller already made reported, so the form
    /// knows its sign-in options from the start instead of probing again.
    public func applyProbe(_ info: VikunjaServerInfo, supportsOAuth: Bool) {
        applyAvailability(localAuth: info.localAuthEnabled, providers: info.oidcProviders, oauth: supportsOAuth)
    }

    /// Silently probes the typed address to learn whether it supports local
    /// auth, without touching `phase` — called as the user types the URL
    /// (debounced by the view) so the password option can enable itself before
    /// the user ever taps "Test Connection". Any failure (unreachable host,
    /// still mid-type) just leaves it unavailable.
    public func checkLocalAuthAvailability() async {
        guard !trimmedURLText.isEmpty,
              let baseURL = try? InstanceURL.normalize(urlText, allowInsecureHTTP: allowInsecureConnection)
        else {
            applyAvailability(localAuth: false, providers: [], oauth: false)
            return
        }
        let provider = clientFactory.makeCapabilityProvider(baseURL: baseURL)
        guard let info = try? await provider.serverInfo() else {
            applyAvailability(localAuth: false, providers: [], oauth: false)
            return
        }
        await applyAvailability(from: provider, info: info)
    }

    /// Probes the typed address without persisting anything — backs a
    /// standalone "test connection" action, distinct from `save()`.
    public func testConnection() async {
        guard canTestConnection else { return }
        phase = .validating
        do {
            let baseURL = try validatedBaseURL()
            let provider = clientFactory.makeCapabilityProvider(baseURL: baseURL)
            let info = try await provider.serverInfo()
            await applyAvailability(from: provider, info: info)
            phase = .success
        } catch is CancellationError {
            phase = .idle
        } catch let error as VikunjaError {
            phase = .failure(Self.message(for: error))
        } catch {
            phase = .failure(error.localizedDescription)
        }
    }

    /// Signs in via `provider`'s own login page, presented in a system browser
    /// session. Bypasses `credentialMode`/`canSave` entirely — tapping a
    /// provider button commits directly, there's nothing else on screen to
    /// fill in first.
    public func signInWithOIDC(_ provider: OIDCProvider) async {
        guard canSignInWithOIDC else { return }
        phase = .validating
        do {
            let baseURL = try validatedBaseURL()
            let snapshot = try await sessionSnapshot()
            let code = try await oidcAuthenticator.authenticate(provider: provider, redirectURI: oidcRedirectURI)
            let session = try await clientFactory.makeAuthService(baseURL: baseURL).loginWithOIDC(
                provider: provider,
                code: code,
                redirectURI: oidcRedirectURI,
            )
            let account = try await storeAccount(
                baseURL: baseURL, authMethod: .oidc, session: session, snapshot: snapshot,
                signInProvider: .init(key: provider.key, name: provider.name),
            )
            await finish(account, user: session.user)
        } catch OIDCAuthError.canceled {
            // The user dismissed the browser session — back to idle, no error
            // banner for what isn't really a failure.
            phase = .idle
        } catch let error as OIDCAuthError {
            phase = .failure(Self.message(for: error))
        } catch is CancellationError {
            phase = .idle
        } catch let error as VikunjaError {
            phase = .failure(Self.message(for: error))
        } catch {
            phase = .failure(error.localizedDescription)
        }
    }

    /// Signs in through the instance's own sign-in page, presented in a
    /// system browser session, and stores the account as `.oauth`. Like
    /// `signInWithOIDC(_:)`, it bypasses `credentialMode`/`canSave`. When
    /// editing, it re-authenticates the same user (any earlier method) and
    /// moves the account to `.oauth`.
    public func signInWithOAuth() async {
        guard canSignInWithOAuth, let oauthClient else { return }
        returnedFromOAuth = false
        phase = .validating
        do {
            let baseURL = try validatedBaseURL()
            let snapshot = try await sessionSnapshot()
            if let snapshot, snapshot.account.userID == nil {
                throw ConnectionIdentityError.unverifiedUser
            }
            let coordinator = oauthClient.makeCoordinator(baseURL: baseURL, clientFactory: clientFactory)
            let session = try await coordinator.signIn { [weak self] in
                self?.returnedFromOAuth = true
            }
            let account = try await storeAccount(
                baseURL: baseURL, authMethod: .oauth, session: session, snapshot: snapshot,
            )
            await finish(account, user: session.user)
        } catch OAuthAuthError.canceled {
            // Dismissing the sign-in page isn't a failure.
            phase = .idle
        } catch let error as OAuthAuthError {
            phase = .failure(Self.message(for: error))
        } catch is CancellationError {
            phase = .idle
        } catch let error as VikunjaError {
            phase = .failure(Self.message(for: error))
        } catch {
            phase = .failure(error.localizedDescription)
        }
    }

    /// Probes the typed address and persists the connection with the
    /// credentials for the selected `credentialMode`. OIDC is not saved here —
    /// it goes through `signInWithOIDC(_:)`.
    public func save() async {
        guard canSave else { return }
        rejectedPassword = false
        rejectedTOTP = false
        rejectedAPIToken = false
        phase = .validating

        // Deliberately doesn't re-probe local-auth availability into
        // `credentialMode` here — this save is already committed to whichever
        // mode the user picked (and filled in the matching fields for), so a
        // flaky re-probe result must not switch it out from under them.
        do {
            let baseURL = try validatedBaseURL()
            let snapshot = try await sessionSnapshot()
            let provider = clientFactory.makeCapabilityProvider(baseURL: baseURL)
            _ = try await provider.serverInfo()
            localAuthAvailable = await provider.supports(.localAuth)

            switch credentialMode {
            case .apiToken:
                let session: AuthSession
                do {
                    session = try await clientFactory.makeAuthService(baseURL: baseURL).loginWithAPIToken(trimmedToken)
                } catch VikunjaError.unauthorized {
                    rejectedAPIToken = true
                    throw VikunjaError.unauthorized
                }
                let account = try await storeAccount(
                    baseURL: baseURL, authMethod: .apiToken, session: session, snapshot: snapshot,
                )
                await finish(account, user: session.user)
            case .password:
                await savePasswordAccount(baseURL: baseURL, snapshot: snapshot)
            case .oidc, .oauth:
                // `canSave` already refused these branches.
                break
            }
        } catch is CancellationError {
            phase = .idle
        } catch let error as VikunjaError {
            phase = .failure(Self.message(for: error))
        } catch {
            phase = .failure(error.localizedDescription)
        }
    }

    /// Clears every typed field and the probe results back to a blank form.
    /// Leaves `phase`/`savedAccount` alone — a wrapper calls this from
    /// `onStored`, after a successful save, and still wants to read those.
    public func resetInputs() {
        displayName = ""
        urlText = ""
        apiToken = ""
        username = ""
        password = ""
        totpPasscode = ""
        awaitingTOTP = false
        rejectedTOTP = false
        allowInsecureConnection = false
        credentialMode = .apiToken
        oidcProviders = []
        oauthAvailable = false
    }

    public func clearAuthenticationAttempt() {
        apiToken = ""
        password = ""
        totpPasscode = ""
        awaitingTOTP = false
        rejectedPassword = false
        rejectedTOTP = false
        rejectedAPIToken = false
        savedAccount = nil
        savedUser = nil
        didReplaceCredentials = false
        phase = .idle
    }

    public func cancelTOTPChallenge() {
        guard awaitingTOTP else { return }
        awaitingTOTP = false
        totpPasscode = ""
        rejectedPassword = false
        rejectedTOTP = false
        phase = .idle
    }

    private func savePasswordAccount(baseURL: URL, snapshot: SessionSnapshot?) async {
        let coordinator = PasswordLoginCoordinator(authService: clientFactory.makeAuthService(baseURL: baseURL))
        let submittedCode = awaitingTOTP
        let state = if submittedCode {
            await coordinator.retryWithTOTP(trimmedTOTP, username: trimmedUsername, password: trimmedPassword)
        } else {
            await coordinator.attempt(username: trimmedUsername, password: trimmedPassword)
        }

        switch state {
        case let .success(session):
            do {
                let account = try await storeAccount(
                    baseURL: baseURL, authMethod: .password, session: session, snapshot: snapshot,
                )
                await finish(account, user: session.user)
            } catch is CancellationError {
                phase = .idle
            } catch let error as VikunjaError {
                phase = .failure(Self.message(for: error))
            } catch {
                phase = .failure(error.localizedDescription)
            }
        case .awaitingTOTP:
            rejectedTOTP = submittedCode
            awaitingTOTP = true
            phase = .idle
        case .failure(.unauthorized):
            rejectedPassword = true
            phase = .failure(String(localized: "Incorrect username or password.", bundle: .module))
        case let .failure(error):
            phase = .failure(Self.message(for: error))
        case .idle, .authenticating:
            phase = .idle
        }
    }

    private struct SessionSnapshot {
        let account: InstanceAccount
        let token: String?
    }

    private func validatedBaseURL() throws -> URL {
        let url = try InstanceURL.normalize(urlText, allowInsecureHTTP: allowInsecureConnection)
        if let editingAccount, url != editingAccount.baseURL {
            throw ConnectionIdentityError.serverChanged
        }
        return url
    }

    private func sessionSnapshot() async throws -> SessionSnapshot? {
        guard let editingAccount else { return nil }
        guard let current = try await accountStore.fetchAccounts().first(where: { $0.id == editingAccount.id }) else {
            throw VikunjaError.notFound
        }
        try editingAccount.validateIdentity(of: current)
        return try await SessionSnapshot(account: current, token: accountStore.token(forAccountID: current.id))
    }

    /// A name-only update is local and does not touch credentials or schedule recovery.
    public func saveName(_ name: String? = nil) async {
        let name = (name ?? displayName).trimmingCharacters(in: .whitespacesAndNewlines)
        guard editingAccount != nil, !name.isEmpty, !isSaving else { return }
        phase = .validating
        do {
            _ = try validatedBaseURL()
            guard var current = try await sessionSnapshot()?.account else { throw VikunjaError.notFound }
            current.displayName = name
            try Task.checkCancellation()
            try await accountStore.updateAccount(current, token: nil)
            didReplaceCredentials = false
            await finish(current)
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failure((error as? VikunjaError)?.displayMessage ?? error.localizedDescription)
        }
    }

    private func storeAccount(
        baseURL: URL, authMethod: InstanceAccount.AuthMethod, session: AuthSession, snapshot: SessionSnapshot?,
        signInProvider: InstanceAccount.SignInProvider? = nil,
    ) async throws -> InstanceAccount {
        try Task.checkCancellation()
        guard session.user.id > 0 else { throw ConnectionIdentityError.unverifiedUser }
        if let snapshot {
            var account = snapshot.account
            guard account.baseURL == baseURL else { throw ConnectionIdentityError.serverChanged }
            if let userID = account.userID, userID != session.user.id {
                throw ConnectionIdentityError.userChanged
            }
            account.displayName = trimmedDisplayName
            account.authMethod = authMethod
            account.signInProvider = signInProvider
            account.userID = session.user.id
            account.username = session.user.username
            account.needsReauthentication = false
            try await accountStore.replaceSession(
                account, token: session.token, expected: snapshot.account, matchingToken: snapshot.token,
            )
            didReplaceCredentials = true
            return account
        }
        let account = InstanceAccount(
            displayName: trimmedDisplayName, baseURL: baseURL, authMethod: authMethod,
            userID: session.user.id, username: session.user.username, signInProvider: signInProvider,
        )
        try await accountStore.addAccount(account, token: session.token)
        didReplaceCredentials = true
        return account
    }

    private func finish(_ account: InstanceAccount, user: User? = nil) async {
        // Register shared recovery before a view can navigate to the saved connection.
        await onStored?(account)
        phase = .success
        savedUser = user
        savedAccount = account
    }

    private func applyAvailability(from provider: CapabilityProvider, info: VikunjaServerInfo) async {
        let localAuth = await provider.supports(.localAuth)
        let oauth = await provider.supports(.oauthServer)
        applyAvailability(localAuth: localAuth, providers: info.oidcProviders, oauth: oauth)
    }

    /// Records what the latest probe reported, and snaps the expanded card
    /// back to `.apiToken` if it landed on an option the form no longer
    /// offers (e.g. the user edited the URL to point at a different server),
    /// so the form never sits expanded on a disabled or hidden card.
    private func applyAvailability(localAuth: Bool, providers: [OIDCProvider], oauth: Bool) {
        localAuthAvailable = localAuth
        oidcProviders = providers
        oauthAvailable = oauth
        if credentialMode == .password, !offersPassword {
            credentialMode = .apiToken
        }
        if credentialMode == .oidc, offeredOIDCProviders.isEmpty {
            credentialMode = .apiToken
        }
    }

    private var trimmedDisplayName: String {
        displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedURLText: String {
        urlText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedToken: String {
        apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedUsername: String {
        username.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedPassword: String {
        password.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedTOTP: String {
        totpPasscode.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func message(for error: OIDCAuthError) -> String {
        switch error {
        case .canceled:
            "" // Handled by the caller before this is ever reached.
        case .noPresentingViewController, .presentationUnavailable, .unsupportedPlatform:
            "Couldn't open the sign-in page. Try again."
        case .missingAuthorizationCode:
            "Sign-in didn't complete. Make sure this app's redirect URI is allowed on your identity"
                + " provider, then try again."
        }
    }

    private static func message(for error: OAuthAuthError) -> String {
        switch error {
        case .canceled:
            "" // Handled by the caller before this is ever reached.
        case .presentationUnavailable:
            String(localized: "Couldn't open your instance's sign-in page. Try again.", bundle: .module)
        case .unsupportedServer:
            String(
                localized: "This instance doesn't offer signing in through its own page. Use an API token instead.",
                bundle: .module,
            )
        case .stateMismatch, .missingAuthorizationCode:
            String(localized: "Sign-in didn't finish. Try again.", bundle: .module)
        }
    }

    private static func message(for error: VikunjaError) -> String {
        error.displayMessage
    }
}

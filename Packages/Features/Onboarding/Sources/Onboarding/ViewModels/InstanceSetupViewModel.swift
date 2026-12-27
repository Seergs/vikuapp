import Foundation
import Observation
import VikunjaCore

/// Drives the "add a connection" screen: the user names an instance, types its
/// address (a bare domain or a full URL, either works) and connects either
/// with an API token or, when the instance reports local auth is enabled,
/// with a username and password (plus a TOTP code, if that account has
/// two-factor enabled), or via one of the instance's OIDC providers. An
/// instance with its own sign-in page (2.3.0+) replaces username & password
/// and OIDC with that page; the core decides which options apply. On save,
/// the address is normalized and probed with `GET /api/v1/info` to confirm
/// it's really a Vikunja instance before the connection is persisted and made
/// active.
///
/// The fields, validation, and the probe/OIDC/password/save flows all live in
/// `VikunjaCore`'s `ConnectionEditorCore`, shared with `Settings`'
/// `ConnectionFormViewModel`. This adds only what's specific to first-run
/// onboarding: after a save, the form clears and the saved-account list
/// reloads.
@MainActor
@Observable
public final class InstanceSetupViewModel {
    private let core: ConnectionEditorCore
    private let accountStore: AccountStoreProtocol

    public private(set) var savedAccounts: [InstanceAccount] = []

    public init(
        accountStore: AccountStoreProtocol,
        clientFactory: InstanceClientFactoryProtocol,
        oidcAuthenticator: OIDCAuthenticating,
        oidcRedirectURI: URL,
        oauthClient: OAuthClientConfiguration? = nil,
    ) {
        self.accountStore = accountStore
        self.core = ConnectionEditorCore(
            editingAccount: nil,
            accountStore: accountStore,
            clientFactory: clientFactory,
            oidcAuthenticator: oidcAuthenticator,
            oidcRedirectURI: oidcRedirectURI,
            oauthClient: oauthClient,
        )
        core.onStored = { [weak self] _ in
            self?.core.resetInputs()
            await self?.loadSavedAccounts()
        }
    }

    /// Fills the form for a server the address screen already found.
    func use(_ server: OnboardingServerDiscovery.Server, at url: URL) {
        displayName = url.host() ?? url.absoluteString
        urlText = url.absoluteString
        allowInsecureConnection = url.scheme == "http"
        core.applyProbe(server.info, supportsOAuth: server.supportsOAuth)
        credentialMode = offersPassword ? .password : .apiToken
    }

    func clearConfirmedInputs() {
        guard savedAccount != nil else { return }
        core.resetInputs()
    }

    public var displayName: String {
        get { core.displayName }
        set { core.displayName = newValue }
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

    var savedUser: User? {
        core.savedUser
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

    /// Whether the latest instance sign-in came back from the instance's page.
    /// See `ConnectionEditorCore.returnedFromOAuth`.
    var returnedFromOAuth: Bool {
        core.returnedFromOAuth
    }

    var rejectedPassword: Bool {
        core.rejectedPassword
    }

    var rejectedAPIToken: Bool {
        core.rejectedAPIToken
    }

    func cancelTOTPChallenge() {
        core.cancelTOTPChallenge()
    }

    public var awaitingTOTP: Bool {
        core.awaitingTOTP
    }

    public var isSaving: Bool {
        core.isSaving
    }

    public var canSave: Bool {
        core.canSave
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

    public func loadSavedAccounts() async {
        savedAccounts = await (try? accountStore.fetchAccounts()) ?? []
    }

    public func checkLocalAuthAvailability() async {
        await core.checkLocalAuthAvailability()
    }

    public func testConnection() async {
        await core.testConnection()
    }

    public func signInWithOIDC(_ provider: OIDCProvider) async {
        await core.signInWithOIDC(provider)
    }

    public func signInWithOAuth() async {
        await core.signInWithOAuth()
    }

    public func saveConnection() async {
        await core.save()
    }
}

import Foundation
import Observation
import VikunjaCore

/// Holds the first-run connection from the moment the address screen finds a
/// server until the person confirms the connection: which ways to sign in it
/// offers, what the person typed, and the outcome.
///
/// The fields, validation, and the OAuth/OIDC/password/save flows all live in
/// `VikunjaCore`'s `ConnectionEditorCore`, shared with `Settings`'
/// `ConnectionFormViewModel`. What was typed is kept after saving, so the
/// sign-in screens don't change while the confirmation slides in, and cleared
/// by `clearConfirmedInputs()`.
@MainActor
@Observable
public final class InstanceSetupViewModel {
    private let core: ConnectionEditorCore

    public init(
        accountStore: AccountStoreProtocol,
        clientFactory: InstanceClientFactoryProtocol,
        oidcAuthenticator: OIDCAuthenticating,
        oidcRedirectURI: URL,
        oauthClient: OAuthClientConfiguration? = nil,
    ) {
        self.core = ConnectionEditorCore(
            editingAccount: nil,
            accountStore: accountStore,
            clientFactory: clientFactory,
            oidcAuthenticator: oidcAuthenticator,
            oidcRedirectURI: oidcRedirectURI,
            oauthClient: oauthClient,
        )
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
    /// `offersPassword` is off and the API token is the only alternative.
    public var offersOAuth: Bool {
        core.offersOAuth
    }

    public var offersPassword: Bool {
        core.offersPassword
    }

    public var canSignInWithOAuth: Bool {
        core.canSignInWithOAuth
    }

    /// Whether the latest instance sign-in came back from the instance's page.
    /// See `ConnectionEditorCore.returnedFromOAuth`.
    var returnedFromOAuth: Bool {
        core.returnedFromOAuth
    }

    var browserCompletionFailure: ConnectionErrorMessage.BrowserCompletion? {
        core.browserCompletionFailure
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

    public var canSignInWithOIDC: Bool {
        core.canSignInWithOIDC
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

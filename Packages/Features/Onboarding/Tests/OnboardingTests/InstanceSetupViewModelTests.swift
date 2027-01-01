import Foundation
@testable import Onboarding
import Testing
import VikunjaCore

@MainActor
struct InstanceSetupViewModelTests {
    private func makeViewModel(
        accountStore: FakeAccountStore = FakeAccountStore(),
        clientFactory: FakeInstanceClientFactory = FakeInstanceClientFactory(),
        oidcAuthenticator: FakeOIDCAuthenticating = FakeOIDCAuthenticating(),
    ) -> InstanceSetupViewModel {
        InstanceSetupViewModel(
            accountStore: accountStore,
            clientFactory: clientFactory,
            oidcAuthenticator: oidcAuthenticator,
            oidcRedirectURI: URL(string: "viku://oidc-callback")!,
            oauthClient: OAuthClientConfiguration(
                authorizer: FakeOAuthAuthorizer(),
                clientID: "viku-ios",
                redirectURI: URL(string: "vikunja-viku://oauth-callback")!,
            ),
        )
    }

    @Test
    func `a found server with its own sign-in page is ready to sign in and reaches confirmation`() async throws {
        let accountStore = FakeAccountStore()
        let clientFactory = FakeInstanceClientFactory()
        clientFactory.supportsOAuth = true
        let user = User(id: 1, username: "sergio")
        clientFactory.authService.oauthResult = .success(AuthSession(token: "oauth-blob", user: user))
        let viewModel = makeViewModel(accountStore: accountStore, clientFactory: clientFactory)

        try viewModel.use(
            .init(info: clientFactory.result.get(), supportsOAuth: true),
            at: #require(URL(string: "https://tasks.example.com")),
        )
        #expect(viewModel.canSignInWithOAuth)
        #expect(viewModel.credentialMode == .apiToken)
        #expect(clientFactory.requestedBaseURLs.isEmpty)

        await viewModel.signInWithOAuth()

        let saved = try #require(viewModel.savedAccount)
        #expect(saved.authMethod == .oauth)
        #expect(accountStore.accounts == [saved])
        #expect(viewModel.savedUser == user)
    }

    @Test
    func `a server error after browser sign-in keeps the chosen instance available for retry`() async throws {
        let accountStore = FakeAccountStore()
        let clientFactory = FakeInstanceClientFactory()
        clientFactory.supportsOAuth = true
        clientFactory.authService.oauthResult = .failure(
            .server(message: #"{"message":"private detail"}"#, statusCode: 500),
        )
        let viewModel = makeViewModel(accountStore: accountStore, clientFactory: clientFactory)
        let url = try #require(URL(string: "https://tasks.example.com"))
        try viewModel.use(.init(info: clientFactory.result.get(), supportsOAuth: true), at: url)

        await viewModel.signInWithOAuth()

        #expect(viewModel.returnedFromOAuth)
        #expect(viewModel.validationState == .failure(
            "Couldn't finish connecting after sign-in. Vikunja returned an error (HTTP 500). "
                + "Try again. If it keeps happening, contact your server administrator.",
        ))
        #expect(viewModel.browserCompletionFailure?.title == "Couldn't finish connecting.")
        #expect(viewModel.browserCompletionFailure?.detail == "The server returned HTTP 500. Try again.")
        #expect(viewModel.urlText == url.absoluteString)
        #expect(viewModel.canSignInWithOAuth)
        #expect(accountStore.accounts.isEmpty)
    }

    @Test
    func `a found server without its own sign-in page keeps the password form`() throws {
        let viewModel = makeViewModel()
        let info = VikunjaServerInfo(
            version: "2.2.0", caldavEnabled: false, totpEnabled: false, registrationEnabled: false,
            localAuthEnabled: true,
        )

        try viewModel.use(
            .init(info: info, supportsOAuth: false), at: #require(URL(string: "http://localhost:3456")),
        )

        #expect(!viewModel.offersOAuth)
        #expect(viewModel.credentialMode == .password)
        #expect(viewModel.allowInsecureConnection)
        #expect(viewModel.displayName == "localhost")
    }

    @Test
    func `can save is false until all fields are filled`() {
        let viewModel = makeViewModel()
        #expect(viewModel.canSave == false)

        viewModel.displayName = "Home"
        #expect(viewModel.canSave == false)

        viewModel.urlText = "tasks.example.com"
        #expect(viewModel.canSave == false)

        viewModel.apiToken = "a-token"
        #expect(viewModel.canSave == true)
    }

    @Test
    func `can save is false when fields are only whitespace`() {
        let viewModel = makeViewModel()
        viewModel.displayName = "   "
        viewModel.urlText = "tasks.example.com"
        viewModel.apiToken = "a-token"

        #expect(viewModel.canSave == false)
    }

    @Test
    func `saving A valid connection probes the normalized URL and persists the account`() async throws {
        let accountStore = FakeAccountStore()
        let clientFactory = FakeInstanceClientFactory()
        let viewModel = makeViewModel(accountStore: accountStore, clientFactory: clientFactory)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.apiToken = "a-token"

        await viewModel.saveConnection()

        #expect(viewModel.validationState == .success)
        #expect(try clientFactory.requestedBaseURLs == [#require(URL(string: "https://tasks.example.com"))])
        #expect(accountStore.accounts.count == 1)
        #expect(accountStore.accounts.first?.displayName == "Home")
        #expect(accountStore.accounts.first?.baseURL == URL(string: "https://tasks.example.com")!)
        #expect(try accountStore.tokens[#require(accountStore.accounts.first?.id)] == "a-token")
    }

    @Test
    func `saving an http address is rejected unless insecure connections are allowed`() async {
        let accountStore = FakeAccountStore()
        let viewModel = makeViewModel(accountStore: accountStore)
        viewModel.displayName = "Local"
        viewModel.urlText = "http://localhost:3456"
        viewModel.apiToken = "a-token"

        await viewModel.saveConnection()

        #expect(viewModel.validationState == .failure("That address uses an insecure http connection."))
        #expect(accountStore.accounts.isEmpty)
    }

    @Test
    func `saving an http address succeeds once insecure connections are allowed`() async throws {
        let accountStore = FakeAccountStore()
        let clientFactory = FakeInstanceClientFactory()
        let viewModel = makeViewModel(accountStore: accountStore, clientFactory: clientFactory)
        viewModel.displayName = "Local"
        viewModel.urlText = "http://localhost:3456"
        viewModel.apiToken = "a-token"
        viewModel.allowInsecureConnection = true

        await viewModel.saveConnection()

        #expect(viewModel.validationState == .success)
        #expect(try clientFactory.requestedBaseURLs == [#require(URL(string: "http://localhost:3456"))])
        #expect(accountStore.accounts.first?.baseURL == URL(string: "http://localhost:3456")!)
    }

    @Test
    func `saving A valid connection exposes the saved account`() async {
        let viewModel = makeViewModel()
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.apiToken = "a-token"
        #expect(viewModel.savedAccount == nil)

        await viewModel.saveConnection()

        #expect(viewModel.savedAccount?.displayName == "Home")
    }

    @Test
    func `redesigned sign-in keeps credentials through verification and clears them after confirmation`() async {
        let clientFactory = FakeInstanceClientFactory()
        let viewModel = makeViewModel(clientFactory: clientFactory)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.credentialMode = .password
        viewModel.username = "sergio"
        viewModel.password = "a-password"

        clientFactory.authService.loginResult = .failure(.totpRequired)
        await viewModel.saveConnection()
        #expect(viewModel.awaitingTOTP)
        #expect(viewModel.username == "sergio")
        #expect(viewModel.password == "a-password")

        viewModel.totpPasscode = "123456"
        clientFactory.authService.loginResult = .success(
            AuthSession(token: "fixture", user: User(id: 1, username: "sergio")),
        )
        await viewModel.saveConnection()

        #expect(viewModel.savedAccount != nil)
        #expect(viewModel.username == "sergio")
        #expect(viewModel.password == "a-password")
        viewModel.clearConfirmedInputs()
        #expect(viewModel.password.isEmpty)
        #expect(viewModel.totpPasscode.isEmpty)
    }

    @Test
    func `only an unauthorized token lookup marks the API token as rejected`() async {
        let clientFactory = FakeInstanceClientFactory()
        let viewModel = makeViewModel(clientFactory: clientFactory)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.apiToken = "fixture-token"
        let serverInfo = clientFactory.result

        clientFactory.authService.apiTokenError = .unauthorized
        await viewModel.saveConnection()
        #expect(viewModel.rejectedAPIToken)
        #expect(viewModel.validationState == .failure(
            "This token is invalid or has expired. Create a new one in Vikunja.",
        ))

        clientFactory.result = .failure(.unauthorized)
        await viewModel.saveConnection()
        #expect(!viewModel.rejectedAPIToken)
        #expect(viewModel.validationState == .failure("The server rejected the sign-in request. Try signing in again."))

        clientFactory.result = serverInfo
        clientFactory.authService.apiTokenError = .server(message: "Missing read permissions.", statusCode: 403)
        await viewModel.saveConnection()
        #expect(!viewModel.rejectedAPIToken)
        #expect(viewModel.validationState == .failure(
            "The server denied access. Ask your Vikunja administrator to check your permissions, then try again.",
        ))
        #expect(viewModel.savedAccount == nil)
    }

    @Test
    func `saving an invalid URL fails without touching the account store`() async {
        let accountStore = FakeAccountStore()
        let viewModel = makeViewModel(accountStore: accountStore)
        viewModel.displayName = "Home"
        viewModel.urlText = "not a url"
        viewModel.apiToken = "a-token"

        await viewModel.saveConnection()

        #expect(viewModel.validationState == .failure("That doesn't look like a valid instance address."))
        #expect(accountStore.addAccountCallCount == 0)
    }

    @Test
    func `saving when the server probe fails surfaces A friendly message and does not persist`() async {
        let accountStore = FakeAccountStore()
        let clientFactory = FakeInstanceClientFactory()
        clientFactory.result = .failure(.network("offline"))
        let viewModel = makeViewModel(accountStore: accountStore, clientFactory: clientFactory)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.apiToken = "a-token"

        await viewModel.saveConnection()

        #expect(
            viewModel.validationState == .failure("Couldn't reach that server. Check the address and your connection."),
        )
        #expect(accountStore.addAccountCallCount == 0)
    }

    @Test
    func `saving when not all fields are filled does nothing`() async {
        let accountStore = FakeAccountStore()
        let clientFactory = FakeInstanceClientFactory()
        let viewModel = makeViewModel(accountStore: accountStore, clientFactory: clientFactory)
        viewModel.displayName = "Home"

        await viewModel.saveConnection()

        #expect(viewModel.validationState == .idle)
        #expect(accountStore.addAccountCallCount == 0)
        #expect(clientFactory.requestedBaseURLs.isEmpty)
    }

    @Test
    func `saving in password mode logs in and persists A password account`() async throws {
        let accountStore = FakeAccountStore()
        let clientFactory = FakeInstanceClientFactory()
        let session = AuthSession(token: "opaque-blob", user: User(id: 1, username: "sergio"))
        clientFactory.authService.loginResult = .success(session)
        let viewModel = makeViewModel(accountStore: accountStore, clientFactory: clientFactory)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.credentialMode = .password
        viewModel.username = "sergio"
        viewModel.password = "hunter2"

        await viewModel.saveConnection()

        #expect(viewModel.validationState == .success)
        #expect(accountStore.accounts.first?.authMethod == .password)
        #expect(try accountStore.tokens[#require(accountStore.accounts.first?.id)] == "opaque-blob")
        #expect(clientFactory.authService.loginCredentials.first?.username == "sergio")
    }

    @Test
    func `saving in password mode with A totpRequired response awaits A code instead of failing`() async {
        let clientFactory = FakeInstanceClientFactory()
        clientFactory.authService.loginResult = .failure(.totpRequired)
        let viewModel = makeViewModel(clientFactory: clientFactory)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.credentialMode = .password
        viewModel.username = "sergio"
        viewModel.password = "hunter2"

        await viewModel.saveConnection()

        #expect(viewModel.awaitingTOTP == true)
        #expect(viewModel.validationState == .idle)
        #expect(viewModel.savedAccount == nil)
    }

    @Test
    func `leaving verification clears the code and keeps the password form ready to retry`() async {
        let clientFactory = FakeInstanceClientFactory()
        clientFactory.authService.loginResult = .failure(.totpRequired)
        let viewModel = makeViewModel(clientFactory: clientFactory)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.credentialMode = .password
        viewModel.username = "sergio"
        viewModel.password = "hunter2"
        await viewModel.saveConnection()
        viewModel.totpPasscode = "123456"

        viewModel.cancelTOTPChallenge()

        #expect(!viewModel.awaitingTOTP)
        #expect(viewModel.totpPasscode.isEmpty)
        #expect(viewModel.canSave)
        await viewModel.saveConnection()
        #expect(clientFactory.authService.loginCredentials.last?.totpPasscode == nil)
        #expect(viewModel.awaitingTOTP)
    }

    @Test
    func `saving in password mode retries with the totp code once awaiting one`() async {
        let accountStore = FakeAccountStore()
        let clientFactory = FakeInstanceClientFactory()
        clientFactory.authService.loginResult = .failure(.totpRequired)
        let viewModel = makeViewModel(accountStore: accountStore, clientFactory: clientFactory)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.credentialMode = .password
        viewModel.username = "sergio"
        viewModel.password = "hunter2"
        await viewModel.saveConnection()
        #expect(viewModel.awaitingTOTP == true)

        let session = AuthSession(token: "opaque-blob", user: User(id: 1, username: "sergio"))
        clientFactory.authService.loginResult = .success(session)
        viewModel.totpPasscode = "123456"
        await viewModel.saveConnection()

        #expect(viewModel.validationState == .success)
        #expect(accountStore.accounts.count == 1)
        #expect(clientFactory.authService.loginCredentials.last?.totpPasscode == "123456")
    }

    @Test
    func `saving in password mode surfaces A wrong password as A failure`() async {
        let clientFactory = FakeInstanceClientFactory()
        clientFactory.authService.loginResult = .failure(.unauthorized)
        let viewModel = makeViewModel(clientFactory: clientFactory)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.credentialMode = .password
        viewModel.username = "sergio"
        viewModel.password = "wrong"

        await viewModel.saveConnection()

        #expect(viewModel.validationState == .failure(
            "Incorrect username or password. If you forgot your password, reset it on your Vikunja website.",
        ))
        #expect(viewModel.savedAccount == nil)
    }

    private static let oidcProvider = OIDCProvider(
        key: "authentik",
        name: "Authentik",
        authURL: URL(string: "https://auth.example.com/o/authorize/")!,
        clientID: "vikunja-client-id",
        scope: "openid email profile",
    )

    @Test
    func `sign in with oidc authenticates then persists an oidc account`() async throws {
        let accountStore = FakeAccountStore()
        let clientFactory = FakeInstanceClientFactory()
        let oidcAuthenticator = FakeOIDCAuthenticating()
        oidcAuthenticator.result = .success("auth-code")
        let session = AuthSession(token: "opaque-blob", user: User(id: 1, username: ""))
        clientFactory.authService.loginResult = .success(session)
        let viewModel = makeViewModel(
            accountStore: accountStore,
            clientFactory: clientFactory,
            oidcAuthenticator: oidcAuthenticator,
        )
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"

        await viewModel.signInWithOIDC(Self.oidcProvider)

        #expect(viewModel.validationState == .success)
        #expect(accountStore.accounts.first?.authMethod == .oidc)
        #expect(try accountStore.tokens[#require(accountStore.accounts.first?.id)] == "opaque-blob")
        #expect(oidcAuthenticator.requestedProviders == [Self.oidcProvider])
    }

    @Test
    func `sign in with oidc surfaces an authentication failure`() async {
        let clientFactory = FakeInstanceClientFactory()
        let oidcAuthenticator = FakeOIDCAuthenticating()
        oidcAuthenticator.result = .failure(VikunjaError.unauthorized)
        let viewModel = makeViewModel(clientFactory: clientFactory, oidcAuthenticator: oidcAuthenticator)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"

        await viewModel.signInWithOIDC(Self.oidcProvider)

        #expect(viewModel.validationState == .failure("The server rejected the sign-in request. Try signing in again."))
        #expect(viewModel.savedAccount == nil)
    }

    @Test
    func `sign in with oidc returns to idle without an error banner when canceled`() async {
        let oidcAuthenticator = FakeOIDCAuthenticating()
        oidcAuthenticator.result = .failure(OIDCAuthError.canceled)
        let viewModel = makeViewModel(oidcAuthenticator: oidcAuthenticator)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"

        await viewModel.signInWithOIDC(Self.oidcProvider)

        #expect(viewModel.validationState == .idle)
        #expect(viewModel.savedAccount == nil)
    }

    @Test
    func `sign in with oidc does nothing when the name or address is missing`() async {
        let oidcAuthenticator = FakeOIDCAuthenticating()
        let viewModel = makeViewModel(oidcAuthenticator: oidcAuthenticator)

        await viewModel.signInWithOIDC(Self.oidcProvider)

        #expect(oidcAuthenticator.requestedProviders.isEmpty)
        #expect(viewModel.validationState == .idle)
    }
}

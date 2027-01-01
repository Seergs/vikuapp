import Foundation
@testable import Settings
import Testing
import VikunjaCore

@MainActor
struct ConnectionFormViewModelTests {
    private func makeAccount(displayName: String = "Home", url: String = "https://tasks.example.com") -> InstanceAccount {
        InstanceAccount(displayName: displayName, baseURL: URL(string: url) ?? URL(filePath: "/"))
    }

    private func makeViewModel(
        mode: ConnectionFormMode,
        store: FakeAccountStore = FakeAccountStore(),
        factory: FakeInstanceClientFactory = FakeInstanceClientFactory(),
        notificationSettingsStore: FakeNotificationSettingsStore = FakeNotificationSettingsStore(),
        teardownNotifications: @escaping (InstanceAccount) async -> Void = { _ in },
        toastPresenter: FakeToastPresenter = FakeToastPresenter(),
        oidcAuthenticator: FakeOIDCAuthenticating = FakeOIDCAuthenticating(),
        oauthAuthorizer: FakeOAuthAuthorizer = FakeOAuthAuthorizer(),
        userRepository: FakeUserRepository? = nil,
        displayNameCache: FakeAccountDisplayNameCaching? = nil,
        serverVersionCache: FakeServerVersionCaching? = nil,
        onActiveAccountChanged: @escaping () -> Void = {},
        onCredentialsStored: @escaping (InstanceAccount) async -> Void = { _ in },
    ) -> ConnectionFormViewModel {
        ConnectionFormViewModel(
            mode: mode,
            accountStore: store,
            clientFactory: factory,
            notificationSettingsStore: notificationSettingsStore,
            teardownNotifications: teardownNotifications,
            toastPresenter: toastPresenter,
            oidcAuthenticator: oidcAuthenticator,
            oidcRedirectURI: URL(string: "viku://oidc-callback")!,
            oauthClient: OAuthClientConfiguration(
                authorizer: oauthAuthorizer,
                clientID: "viku-ios",
                redirectURI: URL(string: "vikunja-viku://oauth-callback")!,
            ),
            userRepository: userRepository,
            displayNameCache: displayNameCache,
            serverVersionCache: serverVersionCache,
            onActiveAccountChanged: onActiveAccountChanged,
            onCredentialsStored: onCredentialsStored,
        )
    }

    @Test(arguments: [
        ("https://tasks.example.com", "tasks.example.com"),
        ("HTTPS://tasks.example.com:8443/tasks", "tasks.example.com:8443/tasks"),
        ("http://tasks.example.com:8080/tasks", "http://tasks.example.com:8080/tasks"),
    ])
    func `connection addresses show the scheme for HTTP but omit HTTPS`(url: String, expected: String) {
        #expect(makeAccount(url: url).displayHost == expected)
    }

    @Test
    func `connection summary refreshes the edited user's name and server version`() async {
        var account = makeAccount(url: "https://secondary.example.com")
        account.userID = 7
        account.username = "old-name"
        let factory = FakeInstanceClientFactory()
        let profile = FakeUserRepository(user: User(id: 7, username: "alex", name: " Alex Rivera "))
        let nameCache = FakeAccountDisplayNameCaching()
        let versionCache = FakeServerVersionCaching()
        let viewModel = makeViewModel(
            mode: .edit(account), factory: factory, userRepository: profile,
            displayNameCache: nameCache, serverVersionCache: versionCache,
        )

        await viewModel.loadConnectionSummary()

        #expect(viewModel.accountDisplayName == "Alex Rivera")
        #expect(viewModel.accountUsername == "alex")
        #expect(viewModel.serverVersion == "0.24.6")
        #expect(factory.requestedBaseURLs == [account.baseURL])
        #expect(nameCache.cached == "Alex Rivera")
        #expect(versionCache.cached[account.id] == "0.24.6")
    }

    @Test
    func `connection summary keeps cached details when offline`() async {
        var account = makeAccount()
        account.username = "alex"
        let profile = FakeUserRepository()
        profile.fetchError = .offline
        let factory = FakeInstanceClientFactory()
        factory.result = .failure(.offline)
        let viewModel = makeViewModel(
            mode: .edit(account), factory: factory, userRepository: profile,
            displayNameCache: FakeAccountDisplayNameCaching(cached: "Alex Rivera"),
            serverVersionCache: FakeServerVersionCaching(cached: [account.id: "2.3.0"]),
        )

        #expect(viewModel.accountDisplayName == "Alex Rivera")
        #expect(viewModel.serverVersion == "2.3.0")
        await viewModel.loadConnectionSummary()

        #expect(viewModel.accountDisplayName == "Alex Rivera")
        #expect(viewModel.accountUsername == "alex")
        #expect(viewModel.serverVersion == "2.3.0")
    }

    private func makeOAuthFactory() -> FakeInstanceClientFactory {
        let factory = FakeInstanceClientFactory()
        factory.supportsLocalAuth = true
        factory.supportsOAuth = true
        factory.authService.oauthResult = .success(
            AuthSession(token: "oauth-blob", user: User(id: 1, username: "sergio")),
        )
        return factory
    }

    @Test(arguments: [InstanceAccount.AuthMethod.password, .oidc])
    func `preferred reauthentication migrates the existing account to oauth and registers recovery`(
        method: InstanceAccount.AuthMethod,
    ) async throws {
        let store = FakeAccountStore()
        let account = InstanceAccount(
            displayName: "Home", baseURL: URL(string: "https://tasks.example.com") ?? URL(filePath: "/"),
            authMethod: method, needsReauthentication: true, userID: 1, username: "sergio",
        )
        try await store.addAccount(account, token: "old-blob")
        let toasts = FakeToastPresenter()
        var recovered: [InstanceAccount] = []
        let viewModel = makeViewModel(
            mode: .edit(account), store: store, factory: makeOAuthFactory(), toastPresenter: toasts,
            onCredentialsStored: { recovered.append($0) },
        )
        await viewModel.loadConnectionSummary()
        #expect(viewModel.prefersVikunjaSignIn)
        #expect(store.accounts.first?.authMethod == method)

        await viewModel.beginReauthentication {}
        #expect(await viewModel.preferredReauthentication() == nil)

        let stored = try #require(store.accounts.first)
        #expect(stored.id == account.id)
        #expect(stored.authMethod == .oauth)
        #expect(!stored.needsReauthentication)
        #expect(recovered.map(\.id) == [account.id])
    }

    @Test
    func `failed renewal and browser cancellation keep the original session and skip recovery`() async throws {
        let store = FakeAccountStore()
        let account = try InstanceAccount(
            displayName: "Home", baseURL: #require(URL(string: "https://tasks.example.com")),
            authMethod: .oauth, needsReauthentication: true, userID: 1,
        )
        try await store.addAccount(account, token: "saved-session")
        let factory = makeOAuthFactory()
        let authorizer = FakeOAuthAuthorizer()
        factory.authService.oauthResult = .failure(.server(message: #"{"message":"private detail"}"#, statusCode: 500))
        var recovered: [InstanceAccount] = []
        let viewModel = makeViewModel(
            mode: .edit(account), store: store, factory: factory, oauthAuthorizer: authorizer,
            onCredentialsStored: { recovered.append($0) },
        )

        await viewModel.beginReauthentication {}
        #expect(await viewModel.preferredReauthentication() == nil)
        viewModel.finishBrowserReauthentication()

        #expect(viewModel.reauthenticationError ==
            "Couldn't finish connecting after sign-in. Vikunja returned an error (HTTP 500). "
            + "Try again. If it keeps happening, contact your server administrator.")
        #expect(viewModel.browserCompletionFailure?.title == "Couldn't finish connecting.")
        #expect(viewModel.browserCompletionFailure?.detail == "The server returned HTTP 500. Try again.")
        #expect(viewModel.urlText == account.baseURL.absoluteString)

        authorizer.error = .canceled
        await viewModel.beginReauthentication {}
        #expect(await viewModel.preferredReauthentication() == nil)
        viewModel.finishBrowserReauthentication()

        #expect(viewModel.reauthenticationError == nil)
        #expect(viewModel.completedSignIn == nil)
        #expect(store.accounts == [account])
        #expect(try await store.token(forAccountID: account.id) == "saved-session")
        #expect(try await store.activeAccount() == account)
        #expect(recovered.isEmpty)
    }

    @Test
    func `add connection keeps entered credentials after a forbidden password sign-in`() async {
        let store = FakeAccountStore()
        let factory = FakeInstanceClientFactory()
        factory.authService.loginResult = .failure(
            .server(message: #"{"message":"Sign-in is forbidden"}"#, statusCode: 403),
        )
        let viewModel = makeViewModel(mode: .create, store: store, factory: factory)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.credentialMode = .password
        viewModel.username = "taylor"
        viewModel.password = "entered-password"

        await viewModel.save()

        #expect(viewModel.validationState == .failure(
            "The server denied access. Ask your Vikunja administrator to check your permissions, then try again.",
        ))
        #expect(viewModel.urlText == "tasks.example.com")
        #expect(viewModel.username == "taylor")
        #expect(viewModel.password == "entered-password")
        #expect(store.accounts.isEmpty)
    }

    @Test
    func `instance sign-in does nothing until the person chooses to sign in again`() async throws {
        let store = FakeAccountStore()
        let account = InstanceAccount(
            displayName: "Home", baseURL: URL(string: "https://tasks.example.com") ?? URL(filePath: "/"),
            authMethod: .password, userID: 1, username: "sergio",
        )
        try await store.addAccount(account, token: "old-blob")
        let viewModel = makeViewModel(mode: .edit(account), store: store, factory: makeOAuthFactory())

        await viewModel.signInWithOAuth()

        #expect(store.accounts.first?.authMethod == .password)
        #expect(viewModel.savedAccount == nil)
    }

    @Test(arguments: [InstanceAccount.AuthMethod.apiToken, .password, .oidc])
    func `credential replacement registers recovery after storage and before navigation`(
        method: InstanceAccount.AuthMethod,
    ) async throws {
        let store = FakeAccountStore()
        var account = makeAccount()
        account.authMethod = method
        account.needsReauthentication = true
        try await store.addAccount(account, token: "expired")
        let factory = FakeInstanceClientFactory()
        factory.authService.loginResult = .success(AuthSession(token: "fresh", user: User(id: 1, username: "sergio")))
        let authenticator = FakeOIDCAuthenticating()
        authenticator.result = .success("code")
        var events: [String] = []
        let viewModel = makeViewModel(
            mode: .edit(account), store: store, factory: factory, oidcAuthenticator: authenticator,
            onActiveAccountChanged: { events.append("navigation") },
            onCredentialsStored: { saved in
                #expect(!saved.needsReauthentication)
                #expect(await (try? store.token(forAccountID: saved.id)) == "fresh")
                events.append("recovery")
            },
        )
        viewModel.isReauthenticating = true
        viewModel.apiToken = "fresh"
        viewModel.username = "sergio"
        viewModel.password = "password"
        if method == .oidc {
            await viewModel.signInWithOIDC(Self.oidcProvider)

        } else {
            await viewModel.save()
        }
        #expect(events == ["recovery"])
        viewModel.finishSavePresentation()
        #expect(viewModel.validationState == .success)
        #expect(events == ["recovery", "navigation"])
    }

    @Test func `failed credential save does not schedule recovery or navigate`() async throws {
        let store = FakeAccountStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "expired")
        store.updateError = .network("Keychain write failed")
        var events: [String] = []
        let viewModel = makeViewModel(
            mode: .edit(account), store: store,
            onActiveAccountChanged: { events.append("navigation") },
            onCredentialsStored: { _ in events.append("recovery") },
        )
        viewModel.apiToken = "fresh"
        await viewModel.save()
        viewModel.finishSavePresentation()
        #expect(events.isEmpty)
        #expect(viewModel.savedAccount == nil)
        #expect(try await store.token(forAccountID: account.id) == "expired")
    }

    @Test func `new connections retain the initial download flow`() async {
        var didRecover = false
        let viewModel = makeViewModel(mode: .create, onCredentialsStored: { _ in didRecover = true })
        viewModel.displayName = "New"
        viewModel.urlText = "https://tasks.example.com"
        viewModel.apiToken = "token"
        await viewModel.save()
        viewModel.finishSavePresentation()
        #expect(viewModel.validationState == .success)
        #expect(!didRecover)
    }

    // MARK: - create mode

    @Test
    func `create mode starts with blank fields and cannot save`() {
        let viewModel = makeViewModel(mode: .create)

        #expect(viewModel.displayName.isEmpty)
        #expect(viewModel.urlText.isEmpty)
        #expect(viewModel.apiToken.isEmpty)
        #expect(viewModel.canSave == false)
        #expect(viewModel.isEditing == false)
    }

    @Test
    func `saving in create mode probes and persists A new account and notifies`() async throws {
        let store = FakeAccountStore()
        var notifiedCount = 0
        let toastPresenter = FakeToastPresenter()
        let viewModel = makeViewModel(
            mode: .create,
            store: store,
            toastPresenter: toastPresenter,
            onActiveAccountChanged: { notifiedCount += 1 },
        )
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.apiToken = "secret"

        await viewModel.save()
        viewModel.finishSavePresentation()

        #expect(viewModel.validationState == .success)
        #expect(viewModel.savedAccount?.displayName == "Home")
        #expect(try await store.fetchAccounts().count == 1)
        #expect(try await store.activeAccount()?.displayName == "Home")
        #expect(notifiedCount == 1)
        #expect(toastPresenter.shownMessages.map(\.message) == ["Connection added"])
    }

    @Test
    func `saving in create mode surfaces A friendly message when the probe fails`() async {
        let factory = FakeInstanceClientFactory()
        factory.result = .failure(.network("offline"))
        let viewModel = makeViewModel(mode: .create, factory: factory)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.apiToken = "secret"

        await viewModel.save()
        viewModel.finishSavePresentation()

        #expect(
            viewModel.validationState == .failure("Couldn't reach that server. Check the address and your connection."),
        )
        #expect(viewModel.savedAccount == nil)
    }

    @Test
    func `saving an http address is rejected unless insecure connections are allowed`() async throws {
        let store = FakeAccountStore()
        let viewModel = makeViewModel(mode: .create, store: store)
        viewModel.displayName = "Local"
        viewModel.urlText = "http://localhost:3456"
        viewModel.apiToken = "secret"

        await viewModel.save()
        viewModel.finishSavePresentation()

        #expect(viewModel.validationState == .failure("That address uses an insecure http connection."))
        let accounts = try await store.fetchAccounts()
        #expect(accounts.isEmpty)
    }

    @Test
    func `saving an http address succeeds once insecure connections are allowed`() async throws {
        let store = FakeAccountStore()
        let viewModel = makeViewModel(mode: .create, store: store)
        viewModel.displayName = "Local"
        viewModel.urlText = "http://localhost:3456"
        viewModel.apiToken = "secret"
        viewModel.allowInsecureConnection = true

        await viewModel.save()
        viewModel.finishSavePresentation()

        #expect(viewModel.validationState == .success)
        #expect(try await store.fetchAccounts().first?.baseURL == URL(string: "http://localhost:3456")!)
    }

    // MARK: - edit mode

    @Test
    func `edit mode prefills name and URL from the existing account`() {
        let account = makeAccount(displayName: "Home", url: "https://tasks.example.com")
        let viewModel = makeViewModel(mode: .edit(account))

        #expect(viewModel.displayName == "Home")
        #expect(viewModel.urlText == "https://tasks.example.com")
        #expect(viewModel.isEditing == true)
        #expect(viewModel.allowInsecureConnection == false)
    }

    @Test
    func `edit mode pre-enables the insecure toggle for an http account`() {
        let account = makeAccount(displayName: "Local", url: "http://localhost:3456")
        let viewModel = makeViewModel(mode: .edit(account))

        #expect(viewModel.allowInsecureConnection == true)
    }

    @Test
    func `name autosave coalesces edits and can flush the latest name when leaving`() async throws {
        let store = FakeAccountStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "original")
        let viewModel = makeViewModel(mode: .edit(account), store: store)
        var saves = 0

        viewModel.displayName = "H"
        viewModel.scheduleNameSave { saves += 1 }
        viewModel.displayName = " Home Office "
        viewModel.scheduleNameSave { saves += 1 }

        #expect(viewModel.draftName == "Home Office")
        #expect(try await store.activeAccount()?.displayName == "Home")
        await viewModel.flushNameSave { saves += 1 }?.value

        #expect(saves == 1)
        #expect(try await store.activeAccount()?.displayName == "Home Office")
        #expect(try await store.token(forAccountID: account.id) == "original")

        viewModel.displayName = "  "
        await viewModel.flushNameSave { saves += 1 }?.value
        #expect(saves == 1)
        #expect(try await store.activeAccount()?.displayName == "Home Office")
    }

    @Test
    func `name autosave persists after a pause without leaving the form`() async throws {
        let store = FakeAccountStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "original")
        let viewModel = makeViewModel(mode: .edit(account), store: store)
        let (saved, completion) = AsyncStream.makeStream(of: String?.self)
        defer { completion.finish() }
        let timeout = Task {
            try? await Task.sleep(for: .seconds(2))
            completion.finish()
        }
        defer { timeout.cancel() }

        viewModel.displayName = "Office"
        viewModel.scheduleNameSave { completion.yield(viewModel.savedName) }

        var results = saved.makeAsyncIterator()
        let savedName = await results.next()
        #expect(savedName == .some("Office"))
        #expect(try await store.activeAccount()?.displayName == "Office")
    }

    @Test
    func `failed autosave preserves the draft for retry`() async throws {
        let store = FakeAccountStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "original")
        store.updateError = .notFound
        let viewModel = makeViewModel(mode: .edit(account), store: store)
        viewModel.displayName = "Office"

        await viewModel.flushNameSave {}?.value

        #expect(viewModel.nameSaveError != nil)
        #expect(viewModel.draftName == "Office")
        #expect(try await store.activeAccount()?.displayName == "Home")

        store.updateError = nil
        await viewModel.flushNameSave {}?.value

        #expect(viewModel.nameSaveError == nil)
        #expect(try await store.activeAccount()?.displayName == "Office")
    }

    @Test
    func `password reauthentication starts with the known username and clears pending codes on cancel`() async throws {
        let store = FakeAccountStore()
        var account = makeAccount()
        account.authMethod = .password
        account.username = "alex"
        try await store.addAccount(account, token: "session")
        let factory = FakeInstanceClientFactory()
        factory.authService.loginResult = .failure(.totpRequired)
        let viewModel = makeViewModel(mode: .edit(account), store: store, factory: factory)

        await viewModel.beginReauthentication {}
        #expect(viewModel.username == "alex")
        viewModel.password = "new-password"
        await viewModel.save()
        #expect(viewModel.awaitingTOTP)
        #expect(!viewModel.rejectedTOTP)

        viewModel.totpPasscode = "111111"
        await viewModel.save()

        #expect(viewModel.awaitingTOTP)
        #expect(viewModel.rejectedTOTP)
        #expect(viewModel.completedSignIn == nil)

        viewModel.cancelReauthentication()
        #expect(!viewModel.awaitingTOTP)
        #expect(!viewModel.rejectedTOTP)
        #expect(viewModel.password.isEmpty)
        #expect(try await store.token(forAccountID: account.id) == "session")
    }

    @Test
    func `legacy sso with no recorded provider waits for a choice if several are offered`() async throws {
        let store = FakeAccountStore()
        var account = makeAccount()
        account.authMethod = .oidc
        try await store.addAccount(account, token: "session")
        let second = OIDCProvider(
            key: "other", name: "Other provider", authURL: Self.oidcProvider.authURL,
            clientID: "client", scope: "openid",
        )
        let factory = FakeInstanceClientFactory()
        factory.result = .success(
            VikunjaServerInfo(
                version: "2.2.0", caldavEnabled: false, totpEnabled: false, registrationEnabled: false,
                oidcProviders: [Self.oidcProvider, second],
            ),
        )
        let viewModel = makeViewModel(mode: .edit(account), store: store, factory: factory)

        await viewModel.beginReauthentication {}
        let choices = await viewModel.preferredReauthentication()

        #expect(choices == .providers([Self.oidcProvider, second]))
        #expect(viewModel.completedSignIn == nil)
        #expect(try await store.token(forAccountID: account.id) == "session")
    }

    @Test(arguments: [InstanceAccount.AuthMethod.password, .oidc, .oauth])
    func `an offline oauth-capable instance keeps the stored session and avoids legacy fallback`(
        method: InstanceAccount.AuthMethod,
    ) async throws {
        let store = FakeAccountStore()
        var account = makeAccount()
        account.authMethod = method
        account.userID = 1
        try await store.addAccount(account, token: "session")
        let factory = makeOAuthFactory()
        let viewModel = makeViewModel(mode: .edit(account), store: store, factory: factory)
        await viewModel.loadConnectionSummary()
        #expect(viewModel.prefersVikunjaSignIn)
        factory.result = .failure(.offline)

        await viewModel.beginReauthentication {}
        #expect(await viewModel.preferredReauthentication() == nil)
        #expect(viewModel.reauthenticationError != nil)
        #expect(viewModel.completedSignIn == nil)
        #expect(try await store.token(forAccountID: account.id) == "session")
    }

    @Test(arguments: [true, false])
    func `password reauthentication stays legacy without oauth or verified identity`(supportsOAuth: Bool) async throws {
        let store = FakeAccountStore()
        var account = makeAccount()
        account.authMethod = .password
        if !supportsOAuth {
            account.userID = 1
        }
        try await store.addAccount(account, token: "session")
        let factory = makeOAuthFactory()
        factory.supportsOAuth = supportsOAuth
        let viewModel = makeViewModel(mode: .edit(account), store: store, factory: factory)

        await viewModel.loadConnectionSummary()
        #expect(!viewModel.prefersVikunjaSignIn)
        await viewModel.beginReauthentication {}
        #expect(await viewModel.preferredReauthentication() == .password)
        #expect(try await store.token(forAccountID: account.id) == "session")
    }

    @Test
    func `connection details read expired state from the latest stored account`() async throws {
        let store = FakeAccountStore()
        var account = makeAccount()
        account.authMethod = .password
        try await store.addAccount(account, token: "session")
        let viewModel = makeViewModel(mode: .edit(account), store: store)
        #expect(!viewModel.needsReauthentication)

        let renewed = try await store.updateSession(
            for: account, matchingToken: "session", token: nil, needsReauthentication: true,
        )
        #expect(renewed)
        await viewModel.load()

        #expect(viewModel.needsReauthentication)
    }

    @Test(arguments: [InstanceAccount.AuthMethod.password, .oauth])
    func `a server without oauth allows switching the same connection to a token`(
        currentMethod: InstanceAccount.AuthMethod,
    ) async throws {
        let store = FakeAccountStore()
        var account = makeAccount()
        account.authMethod = currentMethod
        account.userID = 1
        try await store.addAccount(account, token: "old-session")
        let viewModel = makeViewModel(mode: .edit(account), store: store)

        #expect(viewModel.alternativeSignInMethods.isEmpty)
        await viewModel.loadConnectionSummary()
        #expect(viewModel.alternativeSignInMethods == [.apiToken])

        await viewModel.beginReauthentication {}
        #expect(await viewModel.reauthenticate(using: .apiToken) == .apiToken)
        viewModel.apiToken = "new-token"
        await viewModel.save()

        let saved = try #require(viewModel.completedSignIn)
        #expect(saved.id == account.id)
        #expect(saved.baseURL == account.baseURL)
        #expect(saved.userID == account.userID)
        #expect(saved.authMethod == .apiToken)
        #expect(try await store.token(forAccountID: account.id) == "new-token")
    }

    @Test
    func `legacy alternatives include available methods and exclude the saved provider`() async {
        var account = makeAccount()
        account.authMethod = .oidc
        account.signInProvider = .init(key: Self.oidcProvider.key, name: Self.oidcProvider.name)
        let alternate = OIDCProvider(
            key: "alternate", name: "Alternate", authURL: Self.oidcProvider.authURL,
            clientID: "client", scope: "openid",
        )
        let factory = FakeInstanceClientFactory()
        factory.supportsLocalAuth = true
        factory.result = .success(
            VikunjaServerInfo(
                version: "2.2.0", caldavEnabled: false, totpEnabled: false, registrationEnabled: false,
                oidcProviders: [Self.oidcProvider, alternate],
            ),
        )
        let viewModel = makeViewModel(mode: .edit(account), factory: factory)

        await viewModel.loadConnectionSummary()

        #expect(viewModel.alternativeSignInMethods == [.password, .apiToken, .oidc(alternate)])
    }

    @Test(arguments: [InstanceAccount.AuthMethod.apiToken, .password, .oidc, .oauth])
    func `an oauth-capable server hides alternate sign-in methods`(
        method: InstanceAccount.AuthMethod,
    ) async {
        var account = makeAccount()
        account.authMethod = method
        account.userID = 1
        let factory = makeOAuthFactory()
        factory.result = .success(
            VikunjaServerInfo(
                version: "2.4.0", caldavEnabled: false, totpEnabled: true, registrationEnabled: false,
                oidcProviders: [Self.oidcProvider],
            ),
        )
        let viewModel = makeViewModel(mode: .edit(account), factory: factory)

        await viewModel.loadConnectionSummary()

        #expect(viewModel.alternativeSignInMethods.isEmpty)
    }

    @Test(arguments: [false, true])
    func `an alternate method is rechecked before use`(serverNowSupportsOAuth: Bool) async throws {
        let store = FakeAccountStore()
        var account = makeAccount()
        account.authMethod = .password
        account.userID = 1
        try await store.addAccount(account, token: "original")
        let factory = FakeInstanceClientFactory()
        let viewModel = makeViewModel(mode: .edit(account), store: store, factory: factory)
        await viewModel.loadConnectionSummary()
        #expect(viewModel.alternativeSignInMethods == [.apiToken])

        if serverNowSupportsOAuth {
            factory.supportsOAuth = true
        } else {
            factory.result = .failure(.offline)
        }
        await viewModel.beginReauthentication {}
        #expect(await viewModel.reauthenticate(using: .apiToken) == nil)

        #expect(viewModel.reauthenticationError != nil)
        #expect(viewModel.completedSignIn == nil)
        #expect(try await store.token(forAccountID: account.id) == "original")
    }

    @Test
    func `changing methods still rejects a token belonging to another server user`() async throws {
        let store = FakeAccountStore()
        var account = makeAccount()
        account.authMethod = .password
        account.userID = 42
        try await store.addAccount(account, token: "original")
        let viewModel = makeViewModel(mode: .edit(account), store: store)

        await viewModel.beginReauthentication {}
        #expect(await viewModel.reauthenticate(using: .apiToken) == .apiToken)
        viewModel.apiToken = "other-user-token"
        await viewModel.save()

        guard case .failure = viewModel.validationState else {
            Issue.record("Expected the alternate credential to be rejected")
            return
        }
        #expect(viewModel.completedSignIn == nil)
        #expect(store.accounts == [account])
        #expect(try await store.token(forAccountID: account.id) == "original")
    }

    @Test
    func `the existing token is masked and its replacement starts blank`() async throws {
        let store = FakeAccountStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "existing-token")
        let viewModel = makeViewModel(mode: .edit(account), store: store)

        await viewModel.load()

        #expect(viewModel.maskedAPIToken == "ex…oken")
        await viewModel.beginReauthentication {}
        #expect(viewModel.apiToken.isEmpty)
        #expect(viewModel.canSave == false)
        #expect(viewModel.showsCredentials)
        #expect(await viewModel.preferredReauthentication() == .apiToken)
    }

    @Test
    func `saving in edit mode updates the account without changing the active pointer`() async throws {
        let store = FakeAccountStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")
        // `second` is active; edit `first`, the inactive one.
        var notifiedCount = 0
        let viewModel = makeViewModel(mode: .edit(first), store: store, onActiveAccountChanged: { notifiedCount += 1 })
        await viewModel.load()
        viewModel.displayName = "Renamed"

        await viewModel.save()
        viewModel.finishSavePresentation()

        #expect(viewModel.validationState == .success)
        #expect(try await store.fetchAccounts().first { $0.id == first.id }?.displayName == "Renamed")
        #expect(try await store.activeAccount() == second)
        // The active account's identity/shape didn't change, but the callback
        // still fires uniformly on every successful save — see the view
        // model's doc comment.
        #expect(notifiedCount == 1)
    }

    @Test
    func `saving in edit mode rotates the token when changed`() async throws {
        let store = FakeAccountStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "old-token")
        let viewModel = makeViewModel(mode: .edit(account), store: store)
        await viewModel.load()
        viewModel.isReauthenticating = true
        viewModel.apiToken = "new-token"

        await viewModel.save()
        viewModel.finishSavePresentation()

        #expect(try await store.token(forAccountID: account.id) == "new-token")
    }

    @Test
    func `delete connection removes the account when another one exists`() async throws {
        let store = FakeAccountStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")
        let viewModel = makeViewModel(mode: .edit(first), store: store)

        viewModel.displayName = "Unsaved name"
        let didDelete = await viewModel.deleteConnection()

        #expect(didDelete == true)
        #expect(viewModel.flushNameSave {} == nil)
        #expect(try await store.fetchAccounts().map(\.id) == [second.id])
    }

    @Test
    func `deleting the last connection leaves no account and notifies the app`() async throws {
        let store = FakeAccountStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "token")
        var notifiedCount = 0
        let viewModel = makeViewModel(
            mode: .edit(account), store: store, onActiveAccountChanged: { notifiedCount += 1 },
        )

        await viewModel.prepareDeletion()
        #expect(viewModel.isLastConnection)
        let didDelete = await viewModel.deleteConnection()

        #expect(didDelete)
        #expect(viewModel.isLastConnection)
        #expect(try await store.fetchAccounts().isEmpty)
        #expect(try await store.activeAccount() == nil)
        #expect(notifiedCount == 1)
    }

    @Test
    func `a connection with others saved is not the last one`() async throws {
        let store = FakeAccountStore()
        let first = makeAccount(displayName: "Home")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(makeAccount(displayName: "Work"), token: "second-token")
        let viewModel = makeViewModel(mode: .edit(first), store: store)

        await viewModel.prepareDeletion()

        #expect(!viewModel.isLastConnection)
    }

    @Test
    func `delete connection notifies only when the deleted account was active`() async throws {
        let store = FakeAccountStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")
        // `second` is active.
        var notifiedCount = 0
        let viewModel = makeViewModel(mode: .edit(second), store: store, onActiveAccountChanged: { notifiedCount += 1 })

        _ = await viewModel.deleteConnection()

        #expect(notifiedCount == 1)
    }

    @Test
    func `delete connection tears down notifications for that account before removing it`() async throws {
        let store = FakeAccountStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")
        var torndownAccountIDs: [InstanceAccount.ID] = []
        var remainingAccountIDsAtTeardown: [InstanceAccount.ID] = []
        let viewModel = makeViewModel(
            mode: .edit(first),
            store: store,
            teardownNotifications: { account in
                torndownAccountIDs.append(account.id)
                remainingAccountIDsAtTeardown = await (try? store.fetchAccounts().map(\.id)) ?? []
            },
        )

        let didDelete = await viewModel.deleteConnection()

        #expect(didDelete == true)
        #expect(torndownAccountIDs == [first.id])
        // Teardown ran while the account's credential still existed — it
        // needs it to delete the webhook server-side.
        #expect(remainingAccountIDsAtTeardown.contains(first.id))
    }

    @Test
    func `notificationsEnabledForThisConnection reflects this account's stored settings, not another's`() async throws {
        let store = FakeAccountStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")
        let settingsStore = FakeNotificationSettingsStore(
            settings: NotificationSettings(isEnabled: true),
            accountID: first.id,
        )
        let viewModel = makeViewModel(mode: .edit(second), store: store, notificationSettingsStore: settingsStore)

        #expect(viewModel.notificationsEnabledForThisConnection == false)
    }

    @Test
    func `delete connection is A no op in create mode`() async {
        let viewModel = makeViewModel(mode: .create)

        let didDelete = await viewModel.deleteConnection()

        #expect(didDelete == false)
    }

    // MARK: - password login

    @Test
    func `checking local auth availability enables the password option without touching validation state`() async {
        let factory = FakeInstanceClientFactory()
        factory.supportsLocalAuth = true
        let viewModel = makeViewModel(mode: .create, factory: factory)
        viewModel.urlText = "tasks.example.com"

        await viewModel.checkLocalAuthAvailability()

        #expect(viewModel.offersPassword == true)
        #expect(viewModel.validationState == .idle)
    }

    @Test
    func `ing connection reverts away from password mode once local auth becomes unavailable`() async {
        let factory = FakeInstanceClientFactory()
        factory.supportsLocalAuth = false
        let viewModel = makeViewModel(mode: .create, factory: factory)
        viewModel.urlText = "tasks.example.com"
        viewModel.credentialMode = .password

        await viewModel.testConnection()

        #expect(viewModel.credentialMode == .apiToken)
    }

    @Test
    func `saving in create mode with password credentials logs in and persists`() async throws {
        let store = FakeAccountStore()
        let factory = FakeInstanceClientFactory()
        let session = AuthSession(token: "opaque-blob", user: User(id: 1, username: "sergio"))
        factory.authService.loginResult = .success(session)
        let viewModel = makeViewModel(mode: .create, store: store, factory: factory)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.credentialMode = .password
        viewModel.username = "sergio"
        viewModel.password = "hunter2"

        await viewModel.save()
        viewModel.finishSavePresentation()

        #expect(viewModel.validationState == .success)
        let accounts = try await store.fetchAccounts()
        #expect(accounts.first?.authMethod == .password)
        #expect(try await store.token(forAccountID: #require(accounts.first?.id)) == "opaque-blob")
    }

    @Test
    func `saving with password credentials and A totpRequired response awaits A code`() async {
        let factory = FakeInstanceClientFactory()
        factory.authService.loginResult = .failure(.totpRequired)
        let viewModel = makeViewModel(mode: .create, factory: factory)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"
        viewModel.credentialMode = .password
        viewModel.username = "sergio"
        viewModel.password = "hunter2"

        await viewModel.save()
        viewModel.finishSavePresentation()

        #expect(viewModel.awaitingTOTP == true)
        #expect(viewModel.validationState == .idle)
        #expect(viewModel.savedAccount == nil)
    }

    @Test
    func `editing an api token account to password credentials logs in and switches auth method`() async throws {
        let store = FakeAccountStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "old-token")
        let factory = FakeInstanceClientFactory()
        let session = AuthSession(token: "opaque-blob", user: User(id: 1, username: "sergio"))
        factory.authService.loginResult = .success(session)
        let viewModel = makeViewModel(mode: .edit(account), store: store, factory: factory)
        viewModel.isReauthenticating = true
        viewModel.credentialMode = .password
        viewModel.username = "sergio"
        viewModel.password = "hunter2"

        await viewModel.save()
        viewModel.finishSavePresentation()

        #expect(viewModel.validationState == .success)
        let updated = try await store.fetchAccounts().first { $0.id == account.id }
        #expect(updated?.authMethod == .password)
        #expect(try await store.token(forAccountID: account.id) == "opaque-blob")
    }

    // MARK: - oidc login

    private static let oidcProvider = OIDCProvider(
        key: "authentik",
        name: "Authentik",
        authURL: URL(string: "https://auth.example.com/o/authorize/")!,
        clientID: "vikunja-client-id",
        scope: "openid email profile",
    )

    @Test
    func `checking local auth availability also populates oidc providers`() async {
        let factory = FakeInstanceClientFactory()
        factory.result = .success(
            VikunjaServerInfo(
                version: "0.24.6",
                caldavEnabled: false,
                totpEnabled: false,
                registrationEnabled: false,
                oidcProviders: [Self.oidcProvider],
            ),
        )
        let viewModel = makeViewModel(mode: .create, factory: factory)
        viewModel.urlText = "tasks.example.com"

        await viewModel.checkLocalAuthAvailability()

        #expect(viewModel.offeredOIDCProviders == [Self.oidcProvider])
    }

    @Test
    func `checking local auth availability clears the options when the address turns invalid`() async {
        let factory = FakeInstanceClientFactory()
        factory.supportsLocalAuth = true
        factory.result = .success(
            VikunjaServerInfo(
                version: "0.24.6",
                caldavEnabled: false,
                totpEnabled: false,
                registrationEnabled: false,
                oidcProviders: [Self.oidcProvider],
            ),
        )
        let viewModel = makeViewModel(mode: .create, factory: factory)
        viewModel.urlText = "tasks.example.com"
        await viewModel.checkLocalAuthAvailability()
        #expect(viewModel.offersPassword == true)
        #expect(viewModel.offeredOIDCProviders == [Self.oidcProvider])

        factory.result = .failure(.network("unreachable"))
        viewModel.urlText = "tasks.broken.example"
        await viewModel.checkLocalAuthAvailability()

        #expect(viewModel.offersPassword == false)
        #expect(viewModel.offeredOIDCProviders.isEmpty)
    }

    @Test
    func `signing in with oidc in create mode authenticates then persists an oidc account`() async throws {
        let store = FakeAccountStore()
        let factory = FakeInstanceClientFactory()
        let oidcAuthenticator = FakeOIDCAuthenticating()
        oidcAuthenticator.result = .success("auth-code")
        let session = AuthSession(token: "opaque-blob", user: User(id: 1, username: ""))
        factory.authService.loginResult = .success(session)
        let viewModel = makeViewModel(
            mode: .create,
            store: store,
            factory: factory,
            oidcAuthenticator: oidcAuthenticator,
        )
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"

        await viewModel.signInWithOIDC(Self.oidcProvider)
        viewModel.finishSavePresentation()

        #expect(viewModel.validationState == .success)
        let accounts = try await store.fetchAccounts()
        #expect(accounts.first?.authMethod == .oidc)
        #expect(accounts.first?.signInProvider == .init(key: Self.oidcProvider.key, name: Self.oidcProvider.name))
        #expect(try await store.token(forAccountID: #require(accounts.first?.id)) == "opaque-blob")
    }

    @Test
    func `signing in with oidc in edit mode switches the existing account's auth method`() async throws {
        let store = FakeAccountStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "old-token")
        let factory = FakeInstanceClientFactory()
        let oidcAuthenticator = FakeOIDCAuthenticating()
        oidcAuthenticator.result = .success("auth-code")
        let session = AuthSession(token: "opaque-blob", user: User(id: 1, username: ""))
        factory.authService.loginResult = .success(session)
        let viewModel = makeViewModel(
            mode: .edit(account),
            store: store,
            factory: factory,
            oidcAuthenticator: oidcAuthenticator,
        )

        viewModel.isReauthenticating = true
        await viewModel.signInWithOIDC(Self.oidcProvider)
        viewModel.finishSavePresentation()

        #expect(viewModel.validationState == .success)
        let updated = try await store.fetchAccounts().first { $0.id == account.id }
        #expect(updated?.authMethod == .oidc)
        #expect(try await store.token(forAccountID: account.id) == "opaque-blob")
    }

    @Test
    func `signing in with oidc surfaces an authentication failure`() async {
        let factory = FakeInstanceClientFactory()
        let oidcAuthenticator = FakeOIDCAuthenticating()
        oidcAuthenticator.result = .failure(VikunjaError.unauthorized)
        let viewModel = makeViewModel(mode: .create, factory: factory, oidcAuthenticator: oidcAuthenticator)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"

        await viewModel.signInWithOIDC(Self.oidcProvider)
        viewModel.finishSavePresentation()

        #expect(viewModel.validationState == .failure("The server rejected the sign-in request. Try signing in again."))
        #expect(viewModel.savedAccount == nil)
    }

    @Test
    func `signing in with oidc returns to idle without an error banner when canceled`() async {
        let oidcAuthenticator = FakeOIDCAuthenticating()
        oidcAuthenticator.result = .failure(OIDCAuthError.canceled)
        let viewModel = makeViewModel(mode: .create, oidcAuthenticator: oidcAuthenticator)
        viewModel.displayName = "Home"
        viewModel.urlText = "tasks.example.com"

        await viewModel.signInWithOIDC(Self.oidcProvider)
        viewModel.finishSavePresentation()

        #expect(viewModel.validationState == .idle)
        #expect(viewModel.savedAccount == nil)
    }

    @Test
    func `default editing saves a name offline without replacing credentials or requesting recovery`() async throws {
        let store = FakeAccountStore()
        var account = makeAccount()
        account.authMethod = .oidc
        try await store.addAccount(account, token: "original")
        let factory = FakeInstanceClientFactory()
        factory.result = .failure(.offline)
        var recoveries = 0
        let viewModel = makeViewModel(
            mode: .edit(account), store: store, factory: factory,
            onCredentialsStored: { _ in recoveries += 1 },
        )
        #expect(!viewModel.showsCredentials)
        viewModel.displayName = "Renamed"
        #expect(viewModel.canSave)
        await viewModel.save()
        viewModel.finishSavePresentation()
        #expect(viewModel.validationState == .success)
        #expect(viewModel.savedAccount?.displayName == "Renamed")
        #expect(try await store.token(forAccountID: account.id) == "original")
        #expect(recoveries == 0)
        #expect(factory.requestedBaseURLs.isEmpty)
    }
}

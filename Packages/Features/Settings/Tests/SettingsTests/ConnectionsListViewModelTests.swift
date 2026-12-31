import Foundation
@testable import Settings
import Testing
import VikunjaCore

@MainActor
struct ConnectionsListViewModelTests {
    private func makeAccount(displayName: String = "Home") -> InstanceAccount {
        InstanceAccount(displayName: displayName, baseURL: URL(string: "https://tasks.example.com")!)
    }

    private func makeViewModel(
        store: FakeAccountStore,
        clientFactory: FakeInstanceClientFactory = FakeInstanceClientFactory(),
        serverVersionCache: FakeServerVersionCaching = FakeServerVersionCaching(),
        toastPresenter: FakeToastPresenter = FakeToastPresenter(),
        hapticPresenter: FakeHapticPresenter = FakeHapticPresenter(),
        profileSource: @escaping (InstanceAccount) -> (AccountDisplayNameCaching, UserRepositoryProtocol)? = { _ in nil },
        avatarSource: @escaping (InstanceAccount) -> (AccountAvatarCaching, UserAvatarRepositoryProtocol)? = { _ in nil },
        onActiveAccountChanged: @escaping (SwitchedConnection) -> Void = { _ in },
    ) -> ConnectionsListViewModel {
        ConnectionsListViewModel(
            accountStore: store,
            clientFactory: clientFactory,
            serverVersionCache: serverVersionCache,
            toastPresenter: toastPresenter,
            hapticPresenter: hapticPresenter,
            profileSource: profileSource,
            avatarSource: avatarSource,
            onActiveAccountChanged: onActiveAccountChanged,
        )
    }

    @Test
    func `load populates accounts and the active ID`() async throws {
        let store = FakeAccountStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")
        let viewModel = makeViewModel(store: store)

        await viewModel.load()

        #expect(viewModel.loadState == .loaded)
        #expect(Set(viewModel.accounts.map(\.id)) == Set([first.id, second.id]))
        #expect(viewModel.activeAccountID == second.id)
        #expect(viewModel.accounts.first == second)
    }

    @Test
    func `the switcher shows the profile name or falls back to the username`() async throws {
        let store = FakeAccountStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")

        let firstCache = FakeAccountDisplayNameCaching()
        let secondCache = FakeAccountDisplayNameCaching()
        let firstRepository = FakeUserRepository(user: User(id: 1, username: "alex", name: " Alex Rivera "))
        let secondRepository = FakeUserRepository(user: User(id: 2, username: "sam", name: " "))
        let viewModel = makeViewModel(store: store, profileSource: { account in
            account.id == first.id ? (firstCache, firstRepository) : (secondCache, secondRepository)
        })

        await viewModel.load()

        #expect(viewModel.profileNames[first.id] == "Alex Rivera")
        #expect(viewModel.profileNames[second.id] == "sam")
        #expect(firstCache.cachedDisplayName() == "Alex Rivera")
        #expect(secondCache.cachedDisplayName() == "sam")

        firstRepository.fetchError = .offline
        secondRepository.fetchError = .offline
        let reopenedSwitcher = makeViewModel(store: store, profileSource: { account in
            account.id == first.id ? (firstCache, firstRepository) : (secondCache, secondRepository)
        })

        await reopenedSwitcher.load()

        #expect(reopenedSwitcher.profileNames[first.id] == "Alex Rivera")
        #expect(reopenedSwitcher.profileNames[second.id] == "sam")
    }

    @Test
    func `offline avatar lookup keeps each cached image with its own connection`() async throws {
        let store = FakeAccountStore()
        var first = makeAccount(displayName: "Home")
        first.username = "alex"
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")
        let firstID = first.id
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP438AAAAQBAYDFKhhdAAAAAElFTkSuQmCC"
        let cache = try TestAvatarCache(data: #require(Data(base64Encoded: png)))
        let repository = TestAvatarRepository()
        let viewModel = makeViewModel(store: store, avatarSource: { account in
            account.id == firstID ? (cache, repository) : nil
        })

        await viewModel.load()

        #expect(viewModel.avatars[first.id]?.width == 1)
        #expect(viewModel.avatars[second.id] == nil)
        #expect(viewModel.activeAccountID == second.id)
    }

    @Test
    func `load surfaces A friendly message on failure`() async {
        let store = FakeAccountStore()
        store.fetchAccountsError = .network("offline")
        let viewModel = makeViewModel(store: store)

        await viewModel.load()

        #expect(viewModel.loadState == .failure("Couldn't reach that server. Check the address and your connection."))
    }

    @Test
    func `load populates each account's server version`() async throws {
        let store = FakeAccountStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")
        let clientFactory = FakeInstanceClientFactory()
        let viewModel = makeViewModel(store: store, clientFactory: clientFactory)

        await viewModel.load()

        #expect(viewModel.serverVersions[first.id] == "0.24.6")
        #expect(viewModel.serverVersions[second.id] == "0.24.6")
    }

    @Test
    func `a failed version probe leaves that account without an entry`() async throws {
        let store = FakeAccountStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "token")
        let clientFactory = FakeInstanceClientFactory()
        clientFactory.result = .failure(.network("offline"))
        let viewModel = makeViewModel(store: store, clientFactory: clientFactory)

        await viewModel.load()

        #expect(viewModel.loadState == .loaded)
        #expect(viewModel.serverVersions[account.id] == nil)
    }

    @Test
    func `load seeds server versions from the cache`() async throws {
        let store = FakeAccountStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "token")
        let clientFactory = FakeInstanceClientFactory()
        clientFactory.result = .failure(.network("offline"))
        let serverVersionCache = FakeServerVersionCaching(cached: [account.id: "0.22.1"])
        let viewModel = makeViewModel(
            store: store,
            clientFactory: clientFactory,
            serverVersionCache: serverVersionCache,
        )

        await viewModel.load()

        #expect(viewModel.serverVersions[account.id] == "0.22.1")
    }

    @Test
    func `a successful probe writes the fresh version through to the cache`() async throws {
        let store = FakeAccountStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "token")
        let clientFactory = FakeInstanceClientFactory()
        let serverVersionCache = FakeServerVersionCaching(cached: [account.id: "0.22.1"])
        let viewModel = makeViewModel(
            store: store,
            clientFactory: clientFactory,
            serverVersionCache: serverVersionCache,
        )

        await viewModel.load()

        #expect(viewModel.serverVersions[account.id] == "0.24.6")
        #expect(serverVersionCache.cached[account.id] == "0.24.6")
    }

    @Test
    func `set active switches the active account and notifies`() async throws {
        let store = FakeAccountStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")
        var notifiedCount = 0
        let viewModel = makeViewModel(store: store, onActiveAccountChanged: { _ in notifiedCount += 1 })
        await viewModel.load()

        await viewModel.setActive(first)

        #expect(viewModel.activeAccountID == first.id)
        #expect(try await store.activeAccount() == first)
        #expect(notifiedCount == 1)
    }

    @Test
    func `switching reports the connection name and the loaded profile`() async throws {
        let store = FakeAccountStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")
        let cache = FakeAccountDisplayNameCaching()
        let repository = FakeUserRepository(user: User(id: 1, username: "alex", name: "Alex Rivera"))
        var switched: [SwitchedConnection] = []
        let viewModel = makeViewModel(
            store: store,
            profileSource: { $0.id == first.id ? (cache, repository) : nil },
            onActiveAccountChanged: { switched.append($0) },
        )
        await viewModel.load()

        await viewModel.setActive(first)

        #expect(switched.map(\.connectionName) == ["Home"])
        #expect(switched.map(\.userDisplayName) == ["Alex Rivera"])
        #expect(switched.first?.confirmationMessage.contains("Home") == true)
    }

    @Test
    func `set active on the already active account does nothing`() async throws {
        let store = FakeAccountStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "token")
        var notifiedCount = 0
        let viewModel = makeViewModel(store: store, onActiveAccountChanged: { _ in notifiedCount += 1 })
        await viewModel.load()

        await viewModel.setActive(account)

        #expect(notifiedCount == 0)
    }

    @Test
    func `switching accounts taps once as the selection moves`() async throws {
        let store = FakeAccountStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")
        let haptics = FakeHapticPresenter()
        let viewModel = makeViewModel(store: store, hapticPresenter: haptics)
        await viewModel.load()

        await viewModel.setActive(second)
        #expect(haptics.played.isEmpty)

        await viewModel.setActive(first, presentSelection: { select in
            #expect(haptics.played.isEmpty)
            select()
            #expect(haptics.played == [.success])
        })
        #expect(haptics.played == [.success])
    }

    @Test
    func `a failed account switch does not play the success haptic`() async throws {
        let store = FakeAccountStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")
        store.setActiveError = .network("offline")
        let haptics = FakeHapticPresenter()
        let toasts = FakeToastPresenter()
        var notifiedCount = 0
        let viewModel = makeViewModel(
            store: store, toastPresenter: toasts, hapticPresenter: haptics,
            onActiveAccountChanged: { _ in notifiedCount += 1 },
        )
        await viewModel.load()

        await viewModel.setActive(first)

        #expect(notifiedCount == 0)
        #expect(viewModel.activeAccountID == second.id)
        #expect(haptics.played.isEmpty)
        #expect(toasts.shownMessages.count == 1)
    }
}

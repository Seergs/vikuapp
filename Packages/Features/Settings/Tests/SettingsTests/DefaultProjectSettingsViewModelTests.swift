import Foundation
@testable import Settings
import Testing
import VikunjaCore

@MainActor
struct DefaultProjectSettingsViewModelTests {
    private func makeViewModel(
        userRepository: FakeUserRepository = FakeUserRepository(),
        projectRepository: FakeProjectRepository = FakeProjectRepository(),
        defaultProjectCache: FakeDefaultProjectCaching = FakeDefaultProjectCaching(),
        timezoneCache: FakeAccountTimezoneCaching = FakeAccountTimezoneCaching(),
        displayNameCache: FakeAccountDisplayNameCaching = FakeAccountDisplayNameCaching(),
        toastPresenter: FakeToastPresenter = FakeToastPresenter(),
        avatarRepository: UserAvatarRepositoryProtocol? = nil,
        avatarCache: AccountAvatarCaching? = nil,
    ) -> DefaultProjectSettingsViewModel {
        DefaultProjectSettingsViewModel(
            userRepository: userRepository,
            projectRepository: projectRepository,
            defaultProjectCache: defaultProjectCache,
            timezoneCache: timezoneCache,
            displayNameCache: displayNameCache,
            toastPresenter: toastPresenter,
            avatarRepository: avatarRepository,
            avatarCache: avatarCache,
        )
    }

    @Test
    func `avatar lookup can use the current profile when loading projects fails`() async {
        let projects = FakeProjectRepository()
        projects.fetchError = .notFound
        let user = FakeUserRepository(user: User(id: 1, username: "alex"))
        let viewModel = makeViewModel(
            userRepository: user, projectRepository: projects, avatarRepository: TestAvatarRepository(),
        )

        await viewModel.load()
        await viewModel.loadAvatar(username: viewModel.accountUsername)

        #expect(viewModel.accountUsername == "alex")
        #expect(viewModel.accountAvatar == nil)
        #expect(viewModel.loadState == .failure(VikunjaError.notFound.displayMessage))
    }

    @Test
    func `cached avatar is available offline and a new image is saved after reconnecting`() async throws {
        let image = try avatarImage()
        let cache = TestAvatarCache(data: image)
        let repository = TestAvatarRepository()
        let viewModel = makeViewModel(avatarRepository: repository, avatarCache: cache)

        await viewModel.loadAvatar(username: nil)
        #expect(viewModel.accountAvatar != nil)

        await viewModel.loadAvatar(username: "alex")
        #expect(viewModel.accountAvatar != nil)
        #expect(await cache.data == image)

        let replacementPNG = "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAADUlEQVR4nGP438AARAAMfgL/"
            + "LyTkkgAAAABJRU5ErkJggg=="
        let replacement = try #require(Data(base64Encoded: replacementPNG))
        await repository.setResult(.success(replacement))
        await viewModel.loadAvatar(username: "alex")
        #expect(viewModel.accountAvatar?.width == 2)
        #expect(await cache.data == replacement)
    }

    @Test
    func `invalid avatar data keeps the cache and a confirmed fallback clears it`() async throws {
        let image = try avatarImage()
        let cache = TestAvatarCache(data: image)
        let repository = TestAvatarRepository()
        let viewModel = makeViewModel(avatarRepository: repository, avatarCache: cache)

        await repository.setResult(.success(Data("invalid".utf8)))
        await viewModel.loadAvatar(username: "alex")
        #expect(viewModel.accountAvatar != nil)
        #expect(await cache.data == image)

        await repository.setResult(.success(nil))
        await viewModel.loadAvatar(username: "alex")
        #expect(viewModel.accountAvatar == nil)
        #expect(await cache.data == nil)
    }

    @Test
    func `cancelled avatar load leaves the cache and display unchanged`() async throws {
        let image = try avatarImage()
        let cache = TestAvatarCache(data: image)
        let (started, signalStart) = AsyncStream<Void>.makeStream()
        let (pending, _) = AsyncStream<Void>.makeStream()
        let repository = TestAvatarRepository {
            signalStart.yield()
            var iterator = pending.makeAsyncIterator()
            _ = await iterator.next()
        }
        await repository.setResult(.success(nil))
        let viewModel = makeViewModel(avatarRepository: repository, avatarCache: cache)
        let load = Task { await viewModel.loadAvatar(username: "alex") }

        var iterator = started.makeAsyncIterator()
        _ = await iterator.next()
        load.cancel()
        await load.value

        #expect(viewModel.accountAvatar != nil)
        #expect(await cache.data == image)
    }

    private func avatarImage() throws -> Data {
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP438AAAAQBAYDFKhhdAAAAAElFTkSuQmCC"
        return try #require(Data(base64Encoded: png))
    }

    // MARK: load

    @Test
    func `load populates projects and the current default project id`() async {
        let userRepository = FakeUserRepository(user: User(id: 1, username: "alex", defaultProjectID: 6))
        let projectRepository = FakeProjectRepository(projects: [
            Project(id: 6, title: "Inbox"),
            Project(id: 7, title: "Work"),
        ])
        let viewModel = makeViewModel(userRepository: userRepository, projectRepository: projectRepository)

        await viewModel.load()

        #expect(viewModel.loadState == .loaded)
        #expect(viewModel.defaultProjectID == 6)
        #expect(viewModel.defaultProjectTitle == "Inbox")
    }

    @Test
    func `defaultProjectTitle is nil when no default project is set`() async {
        let userRepository = FakeUserRepository(user: User(id: 1, username: "alex", defaultProjectID: nil))
        let projectRepository = FakeProjectRepository(projects: [Project(id: 6, title: "Inbox")])
        let viewModel = makeViewModel(userRepository: userRepository, projectRepository: projectRepository)

        await viewModel.load()

        #expect(viewModel.defaultProjectID == nil)
        #expect(viewModel.defaultProjectTitle == nil)
    }

    @Test
    func `load populates the account time zone from the current user`() async {
        let userRepository = FakeUserRepository(user: User(id: 1, username: "alex", timezone: "Europe/Madrid"))
        let viewModel = makeViewModel(userRepository: userRepository)

        await viewModel.load()

        #expect(viewModel.accountTimezone == "Europe/Madrid")
    }

    @Test
    func `load leaves the account time zone nil when the user has none set`() async {
        let userRepository = FakeUserRepository(user: User(id: 1, username: "alex", timezone: nil))
        let viewModel = makeViewModel(userRepository: userRepository)

        await viewModel.load()

        #expect(viewModel.accountTimezone == nil)
    }

    @Test
    func `load surfaces a failure state when fetching projects fails`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.fetchError = .notFound
        let viewModel = makeViewModel(projectRepository: projectRepository)

        await viewModel.load()

        #expect(viewModel.loadState == .failure(VikunjaError.notFound.displayMessage))
    }

    @Test
    func `shows the cached default project title, time zone and display name before load resolves`() {
        let cachedProject = CachedDefaultProject(id: 6, title: "Inbox", hexColor: "ff0000")
        let viewModel = makeViewModel(
            defaultProjectCache: FakeDefaultProjectCaching(cached: cachedProject),
            timezoneCache: FakeAccountTimezoneCaching(cached: "Europe/Madrid"),
            displayNameCache: FakeAccountDisplayNameCaching(cached: "Alex"),
        )

        #expect(viewModel.defaultProjectTitle == "Inbox")
        #expect(viewModel.accountTimezone == "Europe/Madrid")
        #expect(viewModel.accountDisplayName == "Alex")
    }

    @Test
    func `load overwrites the cached title, time zone and display name once it resolves`() async {
        let userRepository = FakeUserRepository(
            user: User(
                id: 1, username: "alex", name: "Alexandra", defaultProjectID: 7, timezone: "America/Mexico_City",
            ),
        )
        let projectRepository = FakeProjectRepository(projects: [Project(id: 7, title: "Work", hexColor: "00ff00")])
        let defaultProjectCache = FakeDefaultProjectCaching(
            cached: CachedDefaultProject(id: 6, title: "Inbox", hexColor: "ff0000"),
        )
        let timezoneCache = FakeAccountTimezoneCaching(cached: "Europe/Madrid")
        let displayNameCache = FakeAccountDisplayNameCaching(cached: "Alex")
        let viewModel = makeViewModel(
            userRepository: userRepository,
            projectRepository: projectRepository,
            defaultProjectCache: defaultProjectCache,
            timezoneCache: timezoneCache,
            displayNameCache: displayNameCache,
        )

        await viewModel.load()

        #expect(viewModel.defaultProjectTitle == "Work")
        #expect(viewModel.accountTimezone == "America/Mexico_City")
        #expect(viewModel.accountDisplayName == "Alexandra")
        #expect(defaultProjectCache.cached == CachedDefaultProject(id: 7, title: "Work", hexColor: "00ff00"))
        #expect(timezoneCache.cached == "America/Mexico_City")
        #expect(displayNameCache.cached == "Alexandra")
    }

    @Test
    func `a failed load keeps showing the cached title, time zone and display name`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.fetchError = .notFound
        let viewModel = makeViewModel(
            projectRepository: projectRepository,
            defaultProjectCache: FakeDefaultProjectCaching(
                cached: CachedDefaultProject(id: 6, title: "Inbox", hexColor: "ff0000"),
            ),
            timezoneCache: FakeAccountTimezoneCaching(cached: "Europe/Madrid"),
            displayNameCache: FakeAccountDisplayNameCaching(cached: "Alex"),
        )

        await viewModel.load()

        #expect(viewModel.loadState == .failure(VikunjaError.notFound.displayMessage))
        #expect(viewModel.defaultProjectTitle == "Inbox")
        #expect(viewModel.accountTimezone == "Europe/Madrid")
        #expect(viewModel.accountDisplayName == "Alex")
    }

    // MARK: pickableProjects

    @Test
    func `pickableProjects excludes favorites, saved filters and archived projects`() async {
        let projectRepository = FakeProjectRepository(projects: [
            Project(id: 6, title: "Inbox"),
            Project(id: -1, title: "Favorites"),
            Project(id: -2, title: "My Open Tasks"),
            Project(id: 7, title: "Done", isArchived: true),
        ])
        let viewModel = makeViewModel(projectRepository: projectRepository)

        await viewModel.load()

        #expect(viewModel.pickableProjects.map(\.id) == [6])
    }

    // MARK: selectDefaultProject

    @Test
    func `selecting a project updates the default project id and the cache`() async {
        let userRepository = FakeUserRepository(user: User(id: 1, username: "alex"))
        let cache = FakeDefaultProjectCaching()
        let viewModel = makeViewModel(userRepository: userRepository, defaultProjectCache: cache)
        let project = Project(id: 6, title: "Inbox", hexColor: "ff0000")

        await viewModel.selectDefaultProject(project)

        #expect(viewModel.defaultProjectID == 6)
        #expect(userRepository.lastUpdatedDefaultProjectID == 6)
        #expect(cache.cached == CachedDefaultProject(id: 6, title: "Inbox", hexColor: "ff0000"))
    }

    @Test
    func `selecting none clears the default project id and the cache`() async throws {
        let userRepository = FakeUserRepository(user: User(id: 1, username: "alex", defaultProjectID: 6))
        let cache = FakeDefaultProjectCaching()
        let viewModel = makeViewModel(userRepository: userRepository, defaultProjectCache: cache)
        await viewModel.load()

        await viewModel.selectDefaultProject(nil)

        #expect(viewModel.defaultProjectID == nil)
        let lastUpdatedID = try #require(userRepository.lastUpdatedDefaultProjectID)
        #expect(lastUpdatedID == nil)
        #expect(cache.cached == nil)
    }

    @Test
    func `a failed update rolls back to the previous default project and shows a toast`() async {
        let userRepository = FakeUserRepository(user: User(id: 1, username: "alex", defaultProjectID: 6))
        userRepository.updateError = .notFound
        let toastPresenter = FakeToastPresenter()
        let viewModel = makeViewModel(userRepository: userRepository, toastPresenter: toastPresenter)
        await viewModel.load()

        await viewModel.selectDefaultProject(Project(id: 7, title: "Work"))

        #expect(viewModel.defaultProjectID == 6)
        #expect(toastPresenter.shownMessages.count == 1)
    }
}

private actor TestAvatarRepository: UserAvatarRepositoryProtocol {
    private var result: Result<Data?, VikunjaError> = .failure(.offline)
    private let onFetch: @Sendable () async -> Void

    init(onFetch: @escaping @Sendable () async -> Void = {}) {
        self.onFetch = onFetch
    }

    func setResult(_ result: Result<Data?, VikunjaError>) {
        self.result = result
    }

    func fetchAvatar(username _: String) async throws -> Data? {
        await onFetch()
        return try result.get()
    }
}

private actor TestAvatarCache: AccountAvatarCaching {
    private(set) var data: Data?

    init(data: Data?) {
        self.data = data
    }

    func cachedAvatar() async -> Data? {
        data
    }

    func setCachedAvatar(_ data: Data?) async {
        self.data = data
    }
}

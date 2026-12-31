import CalendarFeature
import Foundation
import Home
import Kanban
import Onboarding
import Projects
import Search
import Settings
import Tasks
import UIKit
import VikuAuth
import VikuDesignSystem
import VikuNavigation
import VikunjaCore
import VikunjaNetworking
import VikunjaPersistence
import VikuWidgetKit
import WidgetKit

/// Composition root. The only type in the app target allowed to know about
/// concrete `VikunjaNetworking`/`VikuAuth`/`VikunjaPersistence` implementations
/// — it wires them into the `VikunjaCore` protocols each `Features/*` module
/// receives through constructor injection.
@MainActor
final class AppContainer {
    /// Shared by scene-based entry points and app-only intents on a cold launch.
    static let launchContainer = forLaunch()

    let accountStore: AccountStoreProtocol
    /// Session-only identity for rebuilding the active shell after credential
    /// replacement, including when the account's public metadata is unchanged.
    private(set) var credentialRevisions: [InstanceAccount.ID: UUID] = [:]
    let clientFactory: InstanceClientFactoryProtocol
    /// Every saved account's offline cache (projects, saved-filter queries,
    /// their mutation queue and sync bookkeeping) in one shared SQLite
    /// database — see `LocalStore`.
    /// Falls back to the app's own Application Support directory when the
    /// App Group container isn't available (an unprovisioned Simulator
    /// build), the same way every other on-device cache in this app
    /// degrades rather than crashing.
    let localStore: LocalStore
    let executionLifecycle = DatabaseExecutionLifecycle()
    lazy var executionController = AppExecutionController(lifecycle: executionLifecycle)
    /// Shared by `syncCoordinator` and every local-first repository this
    /// container builds, so they agree on whether the network is up right
    /// now.
    let reachabilityMonitor: ReachabilityMonitoring
    let isUITesting: Bool
    /// Keeps every saved account's offline queue draining and local cache
    /// refreshed whenever the network is reachable, independent of which
    /// account is currently active — see `SyncCoordinator`. Started once in
    /// `bootstrap()`.
    let syncCoordinator: SyncCoordinator
    /// Resolves a currently-valid bearer credential per account, transparently
    /// refreshing a password-based session's JWT before it expires — every
    /// `tokenProvider` closure below goes through this instead of reading
    /// `accountStore.token(forAccountID:)` directly, so a password account's
    /// session stays alive without any screen needing to know about it. A
    /// no-op passthrough for API-token accounts.
    let sessionRefresher: PasswordSessionRefresher
    /// Live notification that an account's session can no longer be
    /// renewed — `MainTabView` observes this to prompt the user to sign in
    /// again. See `SessionExpiryCenter`.
    let sessionExpiryCenter = SessionExpiryCenter()
    /// The single toast host for the whole app — see `RootView`'s
    /// `.toastHost(_:)`. Pass this as `ToastPresenting` to any ViewModel that
    /// needs to surface a toast (e.g. `toastPresenter:` in a `make...ViewModel`
    /// factory below); it never needs to import `VikuDesignSystem` itself.
    let toastCenter = ToastCenter()
    /// The app's single Taptic Engine — see `HapticFeedbackCenter`. Pass this
    /// as `HapticFeedbackPresenting` to any ViewModel that needs to fire a
    /// haptic from its own logic (e.g. add a `hapticPresenter:` parameter to
    /// the relevant `make...ViewModel` factory below, exactly like
    /// `toastPresenter:`); the ViewModel never imports `VikuDesignSystem`.
    /// A purely view-driven tap should use `View.vikuHaptic(_:trigger:)`
    /// instead and needs nothing from here.
    let hapticCenter = HapticFeedbackCenter()
    /// See `inlineImageLoader(for:attachmentRepository:)`.
    private var inlineImageLoaders: [String: InlineImageLoader] = [:]
    /// Tracks which project (if any) the visible screen represents, so the
    /// tab-bar quick-add sheet defaults to it — see `QuickAddContext`.
    let quickAddContext = QuickAddContext()
    /// Broadcasts "a task was created" so a project-scoped screen can refresh
    /// live when the quick-add sheet creates a task for it — see
    /// `TaskChangeCenter`.
    let taskChangeCenter = TaskChangeCenter()
    /// The app's single theme preference (light/dark/automatic), read
    /// directly by `RootView` to drive `.preferredColorScheme(_:)` and passed
    /// to `Settings` as `AppThemeStoring` so it can offer the picker.
    let themeCenter: ThemeCenter
    /// Carries a `viku://` deep link (or an `OpenQuickAddIntent`) from
    /// `RootView`'s `.onOpenURL` to the screen that acts on it. The shared
    /// instance, so the App Intent's `perform()` reaches the same router.
    let deepLinkRouter = DeepLinkRouter.shared
    /// On-device cache of each account's Vikunja default project, refreshed
    /// once per launch by `refreshDefaultProject(account:)` and read
    /// by quick add and Siri.
    let defaultProjectStore: DefaultProjectStore
    /// On-device cache of each account's Vikunja time zone, backing
    /// `DefaultProjectSettingsViewModel`'s "Time Zone" row the same way
    /// `defaultProjectStore` backs its "Default Project" row.
    let accountTimezoneStore: AccountTimezoneStore
    /// On-device cache of each account's display name, backing the avatar
    /// initials shown on the Settings landing screen the same way
    /// `accountTimezoneStore` backs its "Time Zone" row.
    let accountDisplayNameStore: AccountDisplayNameStore
    /// On-device cache of each account's signed-in user, so an offline-created
    /// comment can show its real author without a network round trip.
    let currentUserStore: CurrentUserStore
    /// On-device cache of each account's last known per-project
    /// task-completion tallies, shown instantly on the Projects list before
    /// each project's own count request resolves.
    let projectTaskSummaryStore: ProjectTaskSummaryStore
    /// On-device cache of each account's last known Vikunja server version,
    /// shown instantly on the Connections screen before each account's own
    /// probe resolves. See `ServerVersionStore`.
    let serverVersionStore: ServerVersionCaching
    /// On-device storage of the project or saved filter pinned as the Home
    /// tab's content, backing Settings' "Home Screen" row. Unlike
    /// `defaultProjectStore`, this one has no server-side value to
    /// reconcile against — it's the pin's only source of truth.
    let homeSelectionStore: HomeSelectionStore
    private let defaults: UserDefaults
    /// The app's single OIDC browser-authentication coordinator — see
    /// `OIDCAuthCoordinator`. Pass this as `OIDCAuthenticating` to any
    /// ViewModel that offers OIDC sign-in.
    let oidcAuthCoordinator: OIDCAuthenticating = OIDCAuthCoordinator()
    /// The redirect URI OIDC providers must be configured to allow, alongside
    /// each instance's own web frontend — reuses the app's existing
    /// `viku://`/`viku-dev://` deep-link scheme, so no separate URL scheme
    /// registration is needed.
    let oidcRedirectURI: URL = {
        guard let url = URL(string: "\(VikuWidgetConfig.urlScheme)://oidc-callback") else {
            fatalError("oidc redirect URI scheme is invalid")
        }
        return url
    }()

    /// The app's single browser session for signing in through an instance's
    /// own OAuth authorization server (Vikunja 2.3.0+). See
    /// `OAuthWebAuthenticator`.
    let oauthAuthenticator: OAuthAuthorizing = OAuthWebAuthenticator()
    /// Identifies Viku to an instance's OAuth server. Vikunja doesn't register
    /// clients, so nothing has to be configured on the server for it.
    let oauthClientID = "viku-ios"
    /// Vikunja only accepts redirect URIs with a `vikunja-` prefixed scheme, so
    /// this can't reuse the `viku://` deep-link scheme: it prefixes it instead
    /// (`vikunja-viku://`, `vikunja-viku-dev://` in Debug). The browser
    /// session captures the redirect itself, so the scheme needs no
    /// `Info.plist` registration, and admins don't register it anywhere.
    let oauthRedirectURI: URL = {
        guard let url = URL(string: "vikunja-\(VikuWidgetConfig.urlScheme)://oauth-callback") else {
            fatalError("oauth redirect URI scheme is invalid")
        }
        return url
    }()

    /// Lets the connection forms sign in through an instance's own sign-in
    /// page, for whichever address the person types.
    var oauthClient: OAuthClientConfiguration {
        OAuthClientConfiguration(authorizer: oauthAuthenticator, clientID: oauthClientID, redirectURI: oauthRedirectURI)
    }

    /// The app's single task sort preference store, read/written by project
    /// overview view models.
    let taskSortStore: TaskSortStore
    let todayFavoritesPreference: TodayFavoritesPreference

    /// The shortcut dialect quick-add parses with, chosen in Settings.
    private var quickAddSyntaxStores: [UUID: QuickAddSyntaxCenter] = [:]

    func quickAddSyntaxStore(account: InstanceAccount) -> QuickAddSyntaxStore {
        if let existing = quickAddSyntaxStores[account.id] {
            return existing
        }
        let store = QuickAddSyntaxCenter(repository: OfflineQuickAddSettingsRepository(
            localStore: localStore, accountID: account.id, syncRequester: accountSync(for: account),
        ))
        quickAddSyntaxStores[account.id] = store
        return store
    }

    /// Session-only dev-tools state, shared with Settings and Quick Add
    /// through the corresponding VikunjaCore protocols. See `DevToolsCenter`.
    let devToolsCenter = DevToolsCenter()
    /// On-device record of which "What's New" release this device has
    /// already shown — see `WhatsNewSeenVersionStore`. Passed to `Settings`
    /// as `WhatsNewSeenVersionStoring` so its Developer section can offer a
    /// reset, for re-triggering the sheet during manual testing.
    let whatsNewSeenVersionStore: WhatsNewSeenVersionStoring
    /// Decides whether there's a "What's New" release to present right now
    /// — see `WhatsNewPresentationResolver`. Built in `init` (not a default
    /// value) so it can share `whatsNewSeenVersionStore` above rather than
    /// a second store instance. `RootView` is the only caller; go through
    /// `whatsNewContentToPresent(hasCompletedOnboarding:)` below rather
    /// than this directly, so the current app version and the Debug-only
    /// minimum-version bypass stay in one place.
    private let whatsNewPresentationResolver: WhatsNewPresentationResolver
    /// Requests notification authorization, obtains the APNs device token,
    /// and registers it with the push relay — see `PushNotificationCoordinator`.
    /// Pass this as `PushNotificationRegistering` to any ViewModel that
    /// offers the notifications opt-in (the consent modal confirms before
    /// calling `enable(vikunjaUserID:)`).
    let pushNotificationRegistering: PushNotificationRegistering = PushNotificationCoordinator()
    /// The user's notification preferences (master switch, user-level
    /// toggle, enabled projects/events) — see `NotificationSettingsCenter`.
    /// Pass this as `NotificationSettingsStore` to `makeNotificationsViewModel`.
    let notificationSettingsStore: NotificationSettingsStore
    /// The app process's badge preference and updater. Widgets share the
    /// preference and update their local counts independently. Kept as the concrete type
    /// (not just `AppIconBadgeStoring`) since `refreshWidgetSnapshots()`
    /// below calls its `updateBadge(from:)`, which isn't part of that
    /// protocol.
    let appIconBadgeCenter: AppIconBadgeCenter
    /// Requests the OS authorization the app icon badge needs — shared with
    /// push notifications, since iOS exposes one combined permission. Pass
    /// this as `AppIconBadgePermissionRequesting` to `makeAppIconBadgeViewModel`.
    let appIconBadgePermissionRequester: AppIconBadgePermissionRequesting = APNsPermissionCenter.shared

    init(
        accountStore: AccountStoreProtocol = KeychainAccountStore(
            service: VikuWidgetConfig.accountStoreService,
            accessGroup: VikuWidgetConfig.keychainAccessGroup,
        ),
        clientFactory: InstanceClientFactoryProtocol = VikunjaInstanceClientFactory(),
        localStoreDirectory: URL? = nil,
        defaults: UserDefaults = .standard,
        reachabilityMonitor: ReachabilityMonitoring = NWPathReachabilityMonitor(),
        isUITesting: Bool = false,
        appIconBadgePreference: AppIconBadgePreference = AppIconBadgePreference(),
    ) {
        self.isUITesting = isUITesting
        self.defaults = defaults
        self.reachabilityMonitor = reachabilityMonitor
        if let localStoreDirectory {
            do {
                self.localStore = try LocalStore(directory: localStoreDirectory, executionLifecycle: executionLifecycle)
            } catch {
                fatalError("Failed to open isolated local store: \(error)")
            }
        } else {
            self.localStore = Self.makeLocalStore(executionLifecycle: executionLifecycle)
        }
        self.themeCenter = ThemeCenter(defaults: defaults)
        self.defaultProjectStore = DefaultProjectStore(defaults: defaults)
        self.accountTimezoneStore = AccountTimezoneStore(defaults: defaults)
        self.accountDisplayNameStore = AccountDisplayNameStore(defaults: defaults)
        self.currentUserStore = CurrentUserStore(defaults: defaults)
        self.projectTaskSummaryStore = ProjectTaskSummaryStore(defaults: defaults)
        self.homeSelectionStore = HomeSelectionStore(defaults: defaults)
        self.appIconBadgeCenter = AppIconBadgeCenter(defaults: defaults, sharedPreference: appIconBadgePreference)
        self.serverVersionStore = ServerVersionStore(defaults: defaults)
        self.taskSortStore = TaskSortCenter(defaults: defaults)
        self.todayFavoritesPreference = TodayFavoritesSettings(defaults: defaults)
        self.whatsNewSeenVersionStore = WhatsNewSeenVersionStore(defaults: defaults)
        self.notificationSettingsStore = NotificationSettingsCenter(defaults: defaults)
        self.accountStore = accountStore
        self.clientFactory = clientFactory
        let sessionRefresher = PasswordSessionRefresher(
            accountStore: accountStore,
            sessionExpiryReporter: sessionExpiryCenter,
        )
        self.sessionRefresher = sessionRefresher
        self.syncCoordinator = SyncCoordinator(
            localStore: localStore,
            accountStore: accountStore,
            clientFactory: clientFactory,
            reachability: reachabilityMonitor,
            tokenProvider: { account in { try await sessionRefresher.validToken(for: account) } },
            onKanbanCreationRejected: { [toastCenter] accountID in
                guard await (try? accountStore.activeAccount())?.id == accountID else { return }
                await toastCenter.show(
                    String(localized: "Couldn't create the task because the column is full."), style: .error,
                )
            },
            onAccountDataChanged: { [localStore, accountStore, appIconBadgeCenter] in
                WidgetCenter.shared.reloadAllTimelines()
                let state = await TodaySnapshotLoader(
                    accountStore: accountStore,
                    localSnapshotProvider: LocalStoreWidgetSnapshotProvider(localStore: localStore),
                ).loadLocalState()
                if let state {
                    await appIconBadgeCenter.updateBadge(from: state)
                }
            },
        )
        self.whatsNewPresentationResolver = WhatsNewPresentationResolver(
            contentProvider: BundledWhatsNewContentProvider(),
            seenVersionStore: whatsNewSeenVersionStore,
        )
    }

    /// Opens the shared offline database, preferring the App Group
    /// container (so the widget extensions read the same data as their
    /// fallback) and falling back to this app's own Application Support
    /// directory when that container isn't available.
    private static func makeLocalStore(executionLifecycle: DatabaseExecutionLifecycle) -> LocalStore {
        if let store = try? LocalStore(
            appGroupIdentifier: VikuWidgetConfig.appGroupIdentifier, executionLifecycle: executionLifecycle,
        ) {
            return store
        }
        let fallbackDirectory = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VikunjaPersistence", isDirectory: true)
        guard let store = try? LocalStore(directory: fallbackDirectory, executionLifecycle: executionLifecycle) else {
            fatalError("LocalStore: failed to open the local database in the App Group container or the fallback")
        }
        return store
    }

    /// One-time move of Keychain items written before the shared
    /// `keychain-access-group` existed into that group, so the widget can read
    /// the active account and its token. No-op after the first run, and when
    /// `accountStore` isn't the Keychain-backed one (tests). Also starts
    /// `syncCoordinator` observing reachability. Call once on launch.
    func bootstrap() async {
        if let store = accountStore as? KeychainAccountStore {
            try? await store.migrateToAccessGroup()
        }
        await syncCoordinator.start()
    }

    /// `hasCompletedOnboarding: false` only from the exact call site where
    /// `connectedAccount` was just created by onboarding, never a returning
    /// launch — see `WhatsNewPresentationResolver`'s doc comment for why
    /// that's what keeps a fresh install from ever seeing content that
    /// predates its own first launch.
    func whatsNewContentToPresent(hasCompletedOnboarding: Bool) -> WhatsNewContent? {
        guard !isUITesting else { return nil }
        #if DEBUG
        let bypassMinimumVersion = true
        #else
        let bypassMinimumVersion = false
        #endif
        let currentAppVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        return whatsNewPresentationResolver.contentToPresent(
            locale: .current,
            currentAppVersion: currentAppVersion,
            hasCompletedOnboarding: hasCompletedOnboarding,
            bypassMinimumVersion: bypassMinimumVersion,
        )
    }

    /// Reads the shared local state for the badge and requests widget reloads.
    /// Synchronization owns remote downloads; this path never fetches separately.
    func refreshWidgetSnapshots() async {
        guard !isUITesting else { return }
        let localSnapshotProvider = LocalStoreWidgetSnapshotProvider(localStore: localStore)
        let todayLoader = TodaySnapshotLoader(
            accountStore: accountStore,
            localSnapshotProvider: localSnapshotProvider,
        )
        if let state = await todayLoader.loadLocalState() {
            await appIconBadgeCenter.updateBadge(from: state)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Refresh widgets from the committed cache while the writer drains.
    func refreshWidgetSnapshotsBeforeSuspension() {
        executionController.enterBackground { [self] in
            await refreshWidgetSnapshots()
        }
    }

    private func finishBackgroundDatabaseWork() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.refreshWidgetSnapshots() }
            group.addTask { await self.syncCoordinator.waitForCurrentWork() }
            await group.waitForAll()
        }
    }

    /// Refreshes the cached Vikunja default project for `account` from
    /// `GET /api/v1/user` and writes it to `defaultProjectStore`. Called on
    /// launch and on account switch (see `RootView`) — the only place that
    /// request is made, so quick-add reads the cache instead of hitting the
    /// network every time its sheet opens. A failed fetch leaves the previous
    /// cached value untouched.
    func refreshDefaultProject(account: InstanceAccount) async {
        guard let user = try? await currentUser(account: account) else { return }
        currentUserStore.setUser(user, for: account.id)
        defaultProjectStore.setProjectID(user.defaultProjectID, forAccountID: account.id)
        accountTimezoneStore.setCachedTimezone(user.timezone, forAccountID: account.id)
    }

    /// Networking renews first and pins the user read to the same credential it binds.
    private func currentUser(account: InstanceAccount) async throws -> User {
        let factory = clientFactory
        return try await sessionRefresher.currentUser(for: account) { bearer in
            let repository = factory.makeUserRepository(baseURL: account.baseURL, tokenProvider: { bearer })
            return try await repository.fetchCurrentUser()
        }
    }

    /// Reconciles every saved account's webhooks with its own stored
    /// notification settings on launch — notifications can be enabled on
    /// several accounts at once, each reconciled independently, so one
    /// account's failure never blocks another's. Call once on launch, not
    /// on every foreground (see `syncNotificationWebhooks`).
    func syncNotificationWebhooksForAllAccounts() async {
        guard !isUITesting, let accounts = try? await accountStore.fetchAccounts() else { return }
        for account in accounts {
            await syncNotificationWebhooks(account: account)
        }
    }

    /// Reconciles this account's webhooks with its stored notification
    /// settings — see `WebhookSyncCoordinator`. A no-op when notifications
    /// aren't enabled for this account: this never registers for push on
    /// its own, only re-confirms a registration the user already opted into
    /// (`Features/Settings`' Notifications screen). The relay rate-limits
    /// registrations (5/min, burst 5), and re-registering that often isn't
    /// needed anyway: Apple's own guidance for the device token is to
    /// re-register on every launch, not every foreground. Every failure is
    /// silent and leaves the stored settings untouched; the next launch
    /// retries from the same state.
    func syncNotificationWebhooks(account: InstanceAccount) async {
        guard notificationSettingsStore.settings(for: account.id).isEnabled else { return }

        let tokenProvider = tokenProvider(for: account)
        guard let user = try? await currentUser(account: account) else { return }
        currentUserStore.setUser(user, for: account.id)
        guard let registration = try? await pushNotificationRegistering.enable(
            vikunjaUserID: user.id,
            accountID: account.id,
        ) else { return }

        // Reapply this connection's saved choice on launch, including retrying
        // a preference PATCH that failed on an earlier attempt.
        try? await pushNotificationRegistering.updatePreferences(
            groupOverdueNotifications: notificationSettingsStore.settings(for: account.id).groupOverdueNotifications,
            accountID: account.id,
        )

        let projectRepository = clientFactory.makeProjectRepository(
            baseURL: account.baseURL,
            tokenProvider: tokenProvider,
        )
        guard let projects = try? await projectRepository.fetchProjects() else { return }

        // Drop ids for projects that no longer exist (e.g. deleted after
        // being enabled), so the planner never tries to recreate a webhook
        // for a project that's gone.
        var settings = notificationSettingsStore.settings(for: account.id)
        let validProjectIDs = Set(projects.compactMap(\.id.remoteValue))
        let prunedProjectEvents = settings.projectEvents.filter { validProjectIDs.contains($0.key) }
        if prunedProjectEvents.count != settings.projectEvents.count {
            settings.projectEvents = prunedProjectEvents
            notificationSettingsStore.save(settings, for: account.id)
        }

        let webhookRepository = clientFactory.makeWebhookRepository(
            baseURL: account.baseURL,
            tokenProvider: tokenProvider,
        )
        let coordinator = WebhookSyncCoordinator(webhookRepository: webhookRepository)
        try? await coordinator.sync(settings: settings, registration: registration, projects: projects)
    }

    func makeInstanceSetupViewModel() -> InstanceSetupViewModel {
        InstanceSetupViewModel(
            accountStore: accountStore,
            clientFactory: clientFactory,
            oidcAuthenticator: oidcAuthCoordinator,
            oidcRedirectURI: oidcRedirectURI,
            oauthClient: oauthClient,
        )
    }

    func makeTodayViewModel(account: InstanceAccount) -> TodayViewModel {
        let repository = offlineTaskRepository(for: account)
        return TodayViewModel(
            syncTrigger: accountSync(for: account),
            localData: accountSync(for: account),
            taskRepository: repository,
            bulkUpdateRepository: repository,
            projectRepository: offlineProjectRepository(for: account),
            labelRepository: offlineLabelRepository(for: account),
            relationRepository: offlineTaskRelationRepository(for: account),
            toastPresenter: toastCenter,
            hapticPresenter: hapticCenter,
            homeSelectionCache: AccountHomeSelectionCache(store: homeSelectionStore, accountID: account.id),
        )
    }

    func makeCalendarViewModel(account: InstanceAccount) -> CalendarViewModel {
        CalendarViewModel(
            syncTrigger: accountSync(for: account),
            localData: accountSync(for: account),
            taskRepository: offlineTaskRepository(for: account),
            projectRepository: offlineProjectRepository(for: account),
            hapticPresenter: hapticCenter,
            toastPresenter: toastCenter,
        )
    }

    func makeProjectsListViewModel(account: InstanceAccount) -> ProjectsListViewModel {
        let repository = offlineProjectRepository(for: account)
        let taskRepository = offlineTaskRepository(for: account)
        let filterRepository = offlineFilterRepository(for: account)
        return ProjectsListViewModel(
            syncTrigger: accountSync(for: account),
            localData: accountSync(for: account),
            repository: repository,
            taskRepository: taskRepository,
            filterRepository: filterRepository,
            taskSummaryCache: AccountProjectTaskSummaryCache(store: projectTaskSummaryStore, accountID: account.id),
            toastPresenter: toastCenter,
        )
    }

    func makeCreateProjectViewModel(
        parentProjectID: EntityID? = nil,
        account: InstanceAccount,
    ) -> CreateProjectViewModel {
        let repository = offlineProjectRepository(for: account)
        return CreateProjectViewModel(
            parentProjectID: parentProjectID,
            repository: repository,
            toastPresenter: toastCenter,
        )
    }

    func makeEditProjectViewModel(project: Project, account: InstanceAccount) -> EditProjectViewModel {
        let repository = offlineProjectRepository(for: account)
        return EditProjectViewModel(project: project, repository: repository, toastPresenter: toastCenter)
    }

    func makeRenameFilterViewModel(project: Project, account: InstanceAccount) -> RenameFilterViewModel {
        let repository = offlineFilterRepository(for: account)
        return RenameFilterViewModel(project: project, repository: repository, toastPresenter: toastCenter)
    }

    func makeProjectOverviewViewModel(node: ProjectNode, account: InstanceAccount) -> ProjectOverviewViewModel {
        let repository = offlineTaskRepository(for: account)
        let projectRepository = offlineProjectRepository(for: account)
        let labelRepository = offlineLabelRepository(for: account)
        let relationRepository = offlineTaskRelationRepository(for: account)
        let filterRepository = offlineFilterRepository(for: account)
        let reachabilityMonitor = reachabilityMonitor
        return ProjectOverviewViewModel(
            syncTrigger: accountSync(for: account),
            localData: accountSync(for: account),
            project: node.project,
            subprojects: node.children,
            repository: repository,
            bulkUpdateRepository: repository,
            projectRepository: projectRepository,
            labelRepository: labelRepository,
            relationRepository: relationRepository,
            filterRepository: filterRepository,
            capabilityProvider: clientFactory.makeCapabilityProvider(baseURL: account.baseURL),
            kanbanRepository: OfflineKanbanBoardRepository(
                localStore: localStore, accountID: account.id, syncRequester: accountSync(for: account),
                reachability: reachabilityMonitor,
            ),
            viewPreferences: ProjectViewPreferenceStore(defaults: defaults, accountID: account.id),
            toastPresenter: toastCenter,
            hapticPresenter: hapticCenter,
            taskSortStore: taskSortStore,
            quickAddContext: quickAddContext,
            taskChangeBroadcaster: taskChangeCenter,
            reachabilityUpdates: { await reachabilityMonitor.reachabilityUpdates() },
        )
    }

    /// For a project reached from outside the already-loaded projects tree
    /// (`Features/Tasks`' project pill, today) — see `ProjectOverviewRootView`.
    /// No `ProjectNode` is available there, only the bare `Project`, so this
    /// seeds `ProjectOverviewViewModel` with no known subprojects.
    func makeProjectOverviewViewModel(project: Project, account: InstanceAccount) -> ProjectOverviewViewModel {
        makeProjectOverviewViewModel(node: ProjectNode(project: project), account: account)
    }

    /// Projects use durable boards; saved filters use an online source until cross-project storage is supported.
    func makeKanbanBoardViewModel(project: Project, account: InstanceAccount) -> KanbanBoardViewModel {
        let sync = accountSync(for: account)
        let cardOrderStore = KanbanCardOrderStore(defaults: defaults, accountID: account.id)
        // Board source selection stays here: Features use the same snapshot/command contract.
        // Replace this adapter with a durable cross-project source when filters gain offline support.
        if project.kind == .savedFilter {
            let repository = OnlineSavedFilterKanbanRepository(
                projectID: project.id, localStore: localStore, accountID: account.id,
                transport: clientFactory.makeBucketRepository(
                    baseURL: account.baseURL, tokenProvider: tokenProvider(for: account),
                ),
                taskRepository: clientFactory.makeTaskRepository(
                    baseURL: account.baseURL, tokenProvider: tokenProvider(for: account),
                ),
            )
            return KanbanBoardViewModel(
                project: project, repository: repository, orderingRepository: repository,
                cardOrderStore: cardOrderStore,
                syncTrigger: repository, localData: sync,
                toastPresenter: toastCenter, hapticPresenter: hapticCenter,
            )
        }
        let repository = OfflineKanbanBoardRepository(
            localStore: localStore, accountID: account.id, syncRequester: sync, reachability: reachabilityMonitor,
        )
        return KanbanBoardViewModel(
            project: project,
            repository: repository,
            orderingRepository: repository,
            cardOrderStore: cardOrderStore,
            syncTrigger: sync,
            localData: sync,
            toastPresenter: toastCenter,
            hapticPresenter: hapticCenter,
        )
    }

    func makeTaskDetailViewModel(task: VikunjaTask, project: Project, account: InstanceAccount) -> TaskDetailViewModel {
        let tokenProvider = tokenProvider(for: account)
        let repository = offlineTaskRepository(for: account)
        let labelRepository = offlineLabelRepository(for: account)
        let relationRepository = offlineTaskRelationRepository(for: account)
        let commentRepository = offlineTaskCommentRepository(for: account)
        let attachmentRepository = CachedTaskAttachmentRepository(
            localStore: localStore, accountID: account.id,
            remote: clientFactory.makeTaskAttachmentRepository(baseURL: account.baseURL, tokenProvider: tokenProvider),
            reachability: reachabilityMonitor,
        )
        let projectRepository = offlineProjectRepository(for: account)
        return TaskDetailViewModel(
            syncTrigger: accountSync(for: account),
            localData: accountSync(for: account),
            task: task,
            project: project,
            repository: repository,
            labelRepository: labelRepository,
            relationRepository: relationRepository,
            commentRepository: commentRepository,
            attachmentRepository: attachmentRepository,
            projectRepository: projectRepository,
            toastPresenter: toastCenter,
            hapticPresenter: hapticCenter,
            notificationSettingsStore: notificationSettingsStore,
            accountID: account.id,
            currentUserID: currentUserStore.user(for: account.id)?.id,
            inlineImageLoader: inlineImageLoader(for: account, attachmentRepository: attachmentRepository),
            syntaxStore: quickAddSyntaxStore(account: account),
            taskChangeBroadcaster: taskChangeCenter,
            conflictResolver: taskConflictResolver(for: account),
            commentConflictResolver: commentConflictResolver(for: account),
            descriptionDraftRepository: repository,
            instanceURL: account.baseURL,
        )
    }

    /// One loader per account and instance URL, so its in-memory image cache
    /// outlives a single task screen: reopening a task, or showing the same
    /// picture in a comment, doesn't download it again. Keyed by URL too, so
    /// editing the connection never serves images from the old instance.
    private func inlineImageLoader(
        for account: InstanceAccount,
        attachmentRepository: TaskAttachmentRepositoryProtocol,
    ) -> InlineImageLoader {
        let key = "\(account.id.uuidString)|\(account.baseURL.absoluteString)"
        if let existing = inlineImageLoaders[key] {
            return existing
        }
        let fetcher = PublicImageFetcher()
        let loader = InlineImageLoader(
            instanceURL: account.baseURL,
            attachmentRepository: attachmentRepository,
        ) { url in
            try await fetcher.fetch(url)
        }
        inlineImageLoaders[key] = loader
        return loader
    }

    func resolveProjectWidgetLink(projectID: Int, accountID: UUID) async throws -> Project {
        guard let account = try await accountStore.fetchAccounts().first(where: { $0.id == accountID }) else {
            throw VikunjaError.notFound
        }
        let project = try await offlineProjectRepository(for: account).fetchProject(id: .remote(projectID))
        guard projectID > 0, !project.isArchived else { throw VikunjaError.notFound }
        return project
    }

    /// Resolves a tapped push notification's `task_id` into the task and its
    /// project, for `MainTabView.handleTaskDeepLink`. Only ever called for
    /// `account` already confirmed to be the push's target account — a
    /// mismatch is handled before this by showing a toast instead (switching
    /// accounts automatically is not built yet).
    func resolveTaskDeepLink(id: Int, account: InstanceAccount) async throws -> (VikunjaTask, Project) {
        let projectRepository = offlineProjectRepository(for: account)
        let task = try await resolveTaskForAction(id: id, account: account)
        let project = try await projectRepository.fetchProject(id: task.projectID)
        return (task, project)
    }

    /// Performs a push notification action button's effect (e.g. "Snooze 1h"
    /// on a fired reminder, "Due Tomorrow" on an overdue task) without
    /// opening the app -- called from `AppDelegate.userNotificationCenter(_:didReceive:)`
    /// for any `actionIdentifier` other than a plain tap. `accountKey` is the
    /// push payload's `account_key` (`InstanceAccount.id.uuidString`),
    /// resolved against every saved account rather than just the active one,
    /// since this can run with no screen -- and no "active account" the user
    /// is looking at -- open at all. A silent no-op if the account is no
    /// longer saved or the action identifier is unrecognized, since there's
    /// no UI here to surface an error to.
    func performNotificationAction(_ actionIdentifier: String, taskID: Int, accountKey: String) async throws {
        guard let accounts = try? await accountStore.fetchAccounts(),
              let account = accounts.first(where: { $0.id.uuidString == accountKey })
        else { return }

        let taskRepository = offlineTaskRepository(for: account)
        var task = try await resolveTaskForAction(id: taskID, account: account)

        switch actionIdentifier {
        case PushNotificationActionIdentifier.snoozeReminderOneHour:
            snoozeReminder(on: &task, by: 60 * 60)
        case PushNotificationActionIdentifier.snoozeReminderThreeHours:
            snoozeReminder(on: &task, by: 3 * 60 * 60)
        case PushNotificationActionIdentifier.snoozeReminderOneDay:
            snoozeReminder(on: &task, by: 24 * 60 * 60)
        case PushNotificationActionIdentifier.rescheduleDueTomorrow:
            task.dueDate = Calendar.current.date(byAdding: .day, value: 1, to: Date())
        case PushNotificationActionIdentifier.rescheduleDueNextWeek:
            task.dueDate = Calendar.current.date(byAdding: .day, value: 7, to: Date())
        case PushNotificationActionIdentifier.markTaskDone:
            // Always sets done rather than toggling: the task's actual state
            // isn't known until the fetch above lands, and "mark done" from
            // a notification should never risk un-completing a task someone
            // already finished elsewhere.
            task.isDone = true
        default:
            return
        }

        _ = try await taskRepository.update(task)
    }

    /// Notification/deep-link actions work with cached tasks offline. A cache
    /// miss explicitly synchronizes before resolving a newly received task.
    private func resolveTaskForAction(id: Int, account: InstanceAccount) async throws -> VikunjaTask {
        let repository = offlineTaskRepository(for: account)
        do {
            return try await repository.fetchTask(id: .remote(id))
        } catch VikunjaError.notFound {
            try await accountSync(for: account).refresh(scope: .account)
            return try await repository.fetchTask(id: .remote(id))
        }
    }

    /// Bumps the reminder that just fired (the one at or before now, or the
    /// soonest one if none qualifies) an hour out, converting it to an
    /// absolute reminder in the process. It must drop `relativeTo` rather
    /// than just moving `reminder`: go-vikunja recomputes a relative
    /// reminder's absolute time from the task's due/start/end date on every
    /// single update, including the one `performNotificationAction` is about
    /// to send, which would silently undo the snooze on arrival otherwise.
    private func snoozeReminder(on task: inout VikunjaTask, by duration: TimeInterval) {
        let now = Date()
        let index = task.reminders.firstIndex(where: { $0.reminder <= now })
            ?? task.reminders.indices.min(by: { task.reminders[$0].reminder < task.reminders[$1].reminder })
        guard let index else { return }
        task.reminders[index] = TaskReminder(reminder: now.addingTimeInterval(duration))
    }

    /// - Parameters:
    ///   - preselectedProjectID: snapshotted by the caller (see
    ///     `MainTabView`) at the moment the quick-add sheet is opened — not
    ///     read from `quickAddContext` here, since this factory runs inside a
    ///     SwiftUI view body and an `@Observable` read would rebuild the sheet.
    ///   - preselectedProject: the full project behind that id, snapshotted
    ///     the same way, so the sheet can show it immediately instead of a
    ///     spinner (see `QuickAddTaskViewModel.displayProject`).
    func makeQuickAddTaskViewModel(
        preselectedProjectID: EntityID?,
        preselectedProject: Project?,
        account: InstanceAccount,
        relationContext: QuickAddRelationContext? = nil,
        onTaskCreated: (@MainActor (VikunjaTask) async -> Bool)? = nil,
    ) -> QuickAddTaskViewModel {
        QuickAddTaskViewModel(
            preselectedProjectID: preselectedProjectID,
            preselectedProject: preselectedProject,
            accountDefaultProjectID: defaultProjectStore.projectID(forAccountID: account.id),
            taskRepository: offlineTaskRepository(for: account),
            projectRepository: offlineProjectRepository(for: account),
            toastPresenter: toastCenter,
            hapticPresenter: hapticCenter,
            taskChangeBroadcaster: taskChangeCenter,
            syntaxStore: quickAddSyntaxStore(account: account),
            labelRepository: offlineLabelRepository(for: account),
            defaultProjectCache: AccountDefaultProjectCache(store: defaultProjectStore, accountID: account.id),
            datePreviewStore: BuildConfig.isDevBuild ? devToolsCenter : nil,
            dateParsingContext: .init(
                referenceDate: Date(),
                // Match the app's date pickers and task presentation; freeze the device zone for this sheet.
                timeZone: .current,
                languages: [.spanish, .english],
            ),
            relationContext: relationContext,
            onTaskCreated: onTaskCreated,
        )
    }

    /// Quick Add for a task created from the relation picker in Home, a
    /// project's List, or its Kanban board. It starts in the related task's
    /// project and links the new task once it is saved.
    func makeRelatedTaskViewModel(draft: RelatedTaskDraft, account: InstanceAccount) -> QuickAddTaskViewModel {
        let viewModel = makeQuickAddTaskViewModel(
            preselectedProjectID: draft.task.projectID,
            preselectedProject: draft.project,
            account: account,
            relationContext: QuickAddRelationContext(kind: draft.kind, parentTaskTitle: draft.task.title),
            onTaskCreated: QuickAddRelationContext.linkCreatedTask(
                to: draft.task.id, kind: draft.kind,
                relationRepository: offlineTaskRelationRepository(for: account),
            ),
        )
        viewModel.input = draft.title
        return viewModel
    }

    struct SiriTaskCreation {
        let taskTitle: String
        let projectTitle: String
        let isAwaitingConnectivity: Bool
    }

    func createTaskFromSiri(title: String, account: InstanceAccount) async throws -> SiriTaskCreation {
        try await executionController.withAppIntentExecution {
            let creator = DefaultProjectTaskCreator(
                projectRepository: offlineProjectRepository(for: account),
                taskRepository: offlineTaskRepository(for: account),
            )
            let (task, project) = try await creator.create(
                title: title, defaultProjectID: defaultProjectStore.projectID(forAccountID: account.id),
            )
            taskChangeCenter.taskCreated(projectID: project.id)
            await syncCoordinator.start()
            // Carry the queued sync and widget refresh beyond the intent's response.
            if UIApplication.shared.applicationState == .background {
                executionController.startBackgroundOperation { [self] in
                    await finishBackgroundDatabaseWork()
                }
            }
            let isKnownOffline = await reachabilityMonitor.isKnownOffline
            return SiriTaskCreation(
                taskTitle: task.title, projectTitle: project.title,
                isAwaitingConnectivity: task.id.remoteValue == nil && isKnownOffline,
            )
        }
    }

    func makeManageLabelsViewModel(account: InstanceAccount) -> ManageLabelsViewModel {
        ManageLabelsViewModel(repository: offlineLabelRepository(for: account), toastPresenter: toastCenter)
    }

    func makePendingSyncViewModel(account: InstanceAccount) -> PendingSyncViewModel {
        PendingSyncViewModel(
            provider: localStore, accountID: account.id, toastPresenter: toastCenter,
            creationRecovery: OfflineKanbanCreationRecovery(
                localStore: localStore, accountID: account.id, syncRequester: accountSync(for: account),
            ),
            accountReloader: accountSync(for: account),
            syncTrigger: accountSync(for: account),
        )
    }

    func makeTaskConflictResolutionViewModel(
        operationID: Int64, account: InstanceAccount,
    ) -> TaskConflictResolutionViewModel {
        TaskConflictResolutionViewModel(
            operationID: operationID,
            resolver: taskConflictResolver(for: account),
            toastPresenter: toastCenter,
        )
    }

    func makeCommentConflictResolutionViewModel(
        operationID: Int64, account: InstanceAccount,
    ) -> CommentConflictResolutionViewModel {
        CommentConflictResolutionViewModel(
            operationID: operationID,
            resolver: commentConflictResolver(for: account),
            toastPresenter: toastCenter,
        )
    }

    private func commentConflictResolver(for account: InstanceAccount) -> OfflineTaskCommentConflictResolver {
        OfflineTaskCommentConflictResolver(
            localStore: localStore, accountID: account.id,
            syncTrigger: accountSync(for: account), syncRequester: accountSync(for: account),
        )
    }

    private func taskConflictResolver(for account: InstanceAccount) -> OfflineTaskConflictResolver {
        OfflineTaskConflictResolver(
            localStore: localStore, accountID: account.id,
            syncTrigger: accountSync(for: account), syncRequester: accountSync(for: account),
        )
    }

    func makeNotificationsViewModel(account: InstanceAccount) -> NotificationsViewModel {
        let tokenProvider = tokenProvider(for: account)
        return NotificationsViewModel(
            accountID: account.id,
            webhookRepository: clientFactory.makeWebhookRepository(
                baseURL: account.baseURL,
                tokenProvider: tokenProvider,
            ),
            projectRepository: offlineProjectRepository(for: account),
            userRepository: clientFactory.makeUserRepository(baseURL: account.baseURL, tokenProvider: tokenProvider),
            pushNotificationRegistering: pushNotificationRegistering,
            notificationSettingsStore: notificationSettingsStore,
            toastPresenter: toastCenter,
        )
    }

    func makeAppIconBadgeViewModel() -> AppIconBadgeViewModel {
        AppIconBadgeViewModel(store: appIconBadgeCenter, permissionRequester: appIconBadgePermissionRequester)
    }

    func makeDefaultProjectSettingsViewModel(account: InstanceAccount) -> DefaultProjectSettingsViewModel {
        let tokenProvider = tokenProvider(for: account)
        let avatarRepository = settingsAvatarRepository(for: account)
        return DefaultProjectSettingsViewModel(
            userRepository: clientFactory.makeUserRepository(baseURL: account.baseURL, tokenProvider: tokenProvider),
            projectRepository: offlineProjectRepository(for: account),
            defaultProjectCache: AccountDefaultProjectCache(store: defaultProjectStore, accountID: account.id),
            timezoneCache: AccountTimezoneCache(store: accountTimezoneStore, accountID: account.id),
            displayNameCache: AccountDisplayNameCache(store: accountDisplayNameStore, accountID: account.id),
            toastPresenter: toastCenter,
            avatarRepository: avatarRepository,
            avatarCache: avatarRepository.map { _ in AccountAvatarCache(accountID: account.id) },
        )
    }

    private func settingsAvatarRepository(for account: InstanceAccount) -> UserAvatarRepositoryProtocol? {
        guard account.authMethod != .apiToken else { return nil }
        return clientFactory.makeUserAvatarRepository(
            baseURL: account.baseURL, tokenProvider: tokenProvider(for: account),
        )
    }

    func makeHomeSelectionSettingsViewModel(account: InstanceAccount) -> HomeSelectionSettingsViewModel {
        HomeSelectionSettingsViewModel(
            projectRepository: offlineProjectRepository(for: account),
            store: AccountHomeSelectionCache(store: homeSelectionStore, accountID: account.id),
        )
    }

    func makeConnectionsListViewModel(
        onActiveAccountChanged: @escaping (SwitchedConnection) -> Void,
    ) -> ConnectionsListViewModel {
        ConnectionsListViewModel(
            accountStore: accountStore,
            clientFactory: clientFactory,
            serverVersionCache: serverVersionStore,
            toastPresenter: toastCenter,
            hapticPresenter: hapticCenter,
            profileSource: { [weak self] account in
                guard let self else { return nil }
                return (
                    AccountDisplayNameCache(store: accountDisplayNameStore, accountID: account.id),
                    clientFactory.makeUserRepository(
                        baseURL: account.baseURL,
                        tokenProvider: tokenProvider(for: account),
                    ),
                )
            },
            avatarSource: { [weak self] account in
                guard let self, let repository = settingsAvatarRepository(for: account) else { return nil }
                return (AccountAvatarCache(accountID: account.id), repository)
            },
            onActiveAccountChanged: onActiveAccountChanged,
        )
    }

    func makeConnectionFormViewModel(
        mode: ConnectionFormMode,
        onActiveAccountChanged: @escaping () -> Void,
    ) -> ConnectionFormViewModel {
        let account: InstanceAccount? = if case let .edit(account) = mode {
            account
        } else {
            nil
        }
        let avatarRepository = account.flatMap { settingsAvatarRepository(for: $0) }
        return ConnectionFormViewModel(
            mode: mode,
            accountStore: accountStore,
            clientFactory: clientFactory,
            notificationSettingsStore: notificationSettingsStore,
            teardownNotifications: { [weak self] account in await self?.teardownNotifications(for: account) },
            toastPresenter: toastCenter,
            oidcAuthenticator: oidcAuthCoordinator,
            oidcRedirectURI: oidcRedirectURI,
            oauthClient: oauthClient,
            userRepository: account.map {
                clientFactory.makeUserRepository(baseURL: $0.baseURL, tokenProvider: tokenProvider(for: $0))
            },
            displayNameCache: account.map { AccountDisplayNameCache(store: accountDisplayNameStore, accountID: $0.id) },
            avatarRepository: avatarRepository,
            avatarCache: account.flatMap { account in
                avatarRepository.map { _ in AccountAvatarCache(accountID: account.id) }
            },
            serverVersionCache: serverVersionStore,
            onActiveAccountChanged: onActiveAccountChanged,
            onCredentialsStored: { [weak self] account in
                guard let self else { return }
                await syncCoordinator.credentialsDidChange(accountID: account.id)
                credentialRevisions[account.id] = UUID()
            },
        )
    }

    /// Deletes `account`'s webhooks and unregisters it from the push relay
    /// — called right before the account itself is removed
    /// (`ConnectionFormViewModel.deleteConnection()`), since the credential
    /// needed to delete the webhook server-side goes away with it. A no-op
    /// when notifications aren't enabled for this account. Best effort:
    /// every step is `try?` so a dead credential or an unreachable server
    /// never blocks removing the account — the webhook/relay registration
    /// are then orphaned, a known limitation (see the Notifications docs).
    func teardownNotifications(for account: InstanceAccount) async {
        guard notificationSettingsStore.settings(for: account.id).isEnabled else { return }

        let tokenProvider = tokenProvider(for: account)
        let userRepository = clientFactory.makeUserRepository(baseURL: account.baseURL, tokenProvider: tokenProvider)
        if let user = try? await userRepository.fetchCurrentUser(),
           let registration = try? await pushNotificationRegistering.enable(
               vikunjaUserID: user.id,
               accountID: account.id,
           ) {
            let projectRepository = clientFactory.makeProjectRepository(
                baseURL: account.baseURL,
                tokenProvider: tokenProvider,
            )
            let projects = await (try? projectRepository.fetchProjects()) ?? []
            let webhookRepository = clientFactory.makeWebhookRepository(
                baseURL: account.baseURL,
                tokenProvider: tokenProvider,
            )
            let coordinator = WebhookSyncCoordinator(webhookRepository: webhookRepository)
            try? await coordinator.sync(
                settings: NotificationSettings(),
                registration: registration,
                projects: projects,
            )
        }
        try? await pushNotificationRegistering.disable(accountID: account.id)
    }

    /// Backs the Developer section's way back to the real first run. Settings
    /// otherwise keeps at least one connection. Deleting the app isn't enough,
    /// because the Keychain outlives it.
    func removeAllConnections() async {
        do {
            for account in try await accountStore.fetchAccounts() {
                // Needs the credential that goes away with the account.
                await teardownNotifications(for: account)
                try await accountStore.removeAccount(id: account.id)
            }
        } catch {
            toastCenter.show(error.localizedDescription, style: .error)
        }
        await refreshWidgetSnapshots()
    }

    /// Streams the active account's queued project/task mutations for
    /// `MainTabView`'s per-row sync indicators. Backed by a GRDB
    /// `ValueObservation` in `LocalStore`, so it emits again whenever the
    /// queue changes (enqueue, successful drain, failure, conflict) and needs
    /// no polling. Cancelled when the consuming `.task` is.
    func pendingSyncStatusUpdates(
        account: InstanceAccount,
    ) async -> AsyncThrowingStream<[SyncItemKey: SyncItemStatus], Error> {
        await localStore.observePendingSyncStatuses(accountID: account.id)
    }

    func makeSearchViewModel(account: InstanceAccount) -> SearchViewModel {
        let repository = offlineTaskRepository(for: account)
        return SearchViewModel(
            taskRepository: repository,
            searchRepository: repository,
            projectRepository: offlineProjectRepository(for: account),
            toastPresenter: toastCenter,
            hapticPresenter: hapticCenter,
            syntaxStore: quickAddSyntaxStore(account: account),
        )
    }

    /// Builds the `tokenProvider` closure every `make*Repository` call takes
    /// — routes through `sessionRefresher` so a password account's JWT is
    /// refreshed transparently, and an API-token account passes through with
    /// no behavior change.
    private func tokenProvider(for account: InstanceAccount) -> @Sendable () async throws -> String? {
        let sessionRefresher = sessionRefresher
        return { try await sessionRefresher.validToken(for: account) }
    }

    /// `SyncEngine` pulls and drains every entity with offline support for
    /// an account in one pass, so both `offlineProjectRepository(for:)` and
    /// `offlineLabelRepository(for:)` need this to build its own copy of
    /// `SyncEngine` — `OfflineLabelRepository` also keeps its own second
    /// reference, for `addLabel`/`removeLabel`'s pass-through.
    private func networkLabelRepository(for account: InstanceAccount) -> LabelRepositoryProtocol {
        clientFactory.makeLabelRepository(baseURL: account.baseURL, tokenProvider: tokenProvider(for: account))
    }

    /// `SyncEngine` needs this to pull/drain tasks in the same pass, and
    /// `offlineTaskRepository(for:)` needs it to build its own copy of
    /// `SyncEngine` too (mirrors `networkLabelRepository(for:)`).
    private func networkTaskRepository(for account: InstanceAccount) -> TaskRepositoryProtocol {
        clientFactory.makeTaskRepository(baseURL: account.baseURL, tokenProvider: tokenProvider(for: account))
    }

    /// Same reasoning as `networkTaskRepository(for:)`, for relations —
    /// every `SyncEngine` needs one to pull/drain relations alongside tasks,
    /// and `offlineTaskRelationRepository(for:)` needs it for its own copy.
    private func networkTaskRelationRepository(for account: InstanceAccount) -> TaskRelationRepositoryProtocol {
        clientFactory.makeTaskRelationRepository(baseURL: account.baseURL, tokenProvider: tokenProvider(for: account))
    }

    /// Same reasoning as `networkTaskRelationRepository(for:)`, for comments
    /// — every `SyncEngine` needs one to drain comment mutations, and
    /// `offlineTaskCommentRepository(for:)` needs it for its own copy.
    private func networkTaskCommentRepository(for account: InstanceAccount) -> TaskCommentRepositoryProtocol {
        clientFactory.makeTaskCommentRepository(baseURL: account.baseURL, tokenProvider: tokenProvider(for: account))
    }

    private func networkFilterRepository(for account: InstanceAccount) -> FilterRepositoryProtocol {
        clientFactory.makeFilterRepository(baseURL: account.baseURL, tokenProvider: tokenProvider(for: account))
    }

    private func accountSync(for account: InstanceAccount) -> AccountSync {
        AccountSync(accountID: account.id, coordinator: syncCoordinator, localStore: localStore)
    }

    private func offlineFilterRepository(for account: InstanceAccount) -> FilterRepositoryProtocol {
        OfflineFilterRepository(localStore: localStore, accountID: account.id, syncRequester: accountSync(for: account))
    }

    private func offlineProjectRepository(for account: InstanceAccount) -> ProjectRepositoryProtocol {
        OfflineProjectRepository(
            localStore: localStore,
            accountID: account.id,
            syncRequester: accountSync(for: account),
            reachability: reachabilityMonitor,
        )
    }

    private func offlineLabelRepository(for account: InstanceAccount) -> LabelRepositoryProtocol {
        OfflineLabelRepository(localStore: localStore, accountID: account.id, syncRequester: accountSync(for: account))
    }

    private func offlineTaskRepository(
        for account: InstanceAccount,
    ) -> any TaskRepositoryProtocol & TaskBulkUpdateRepositoryProtocol & TaskSearchRepositoryProtocol
        & TaskDescriptionDraftRepositoryProtocol {
        OfflineTaskRepository(localStore: localStore, accountID: account.id, syncRequester: accountSync(for: account))
    }

    private func offlineTaskRelationRepository(for account: InstanceAccount) -> TaskRelationRepositoryProtocol {
        OfflineTaskRelationRepository(
            localStore: localStore,
            accountID: account.id,
            syncRequester: accountSync(for: account),
        )
    }

    private func offlineTaskCommentRepository(for account: InstanceAccount) -> TaskCommentRepositoryProtocol {
        OfflineTaskCommentRepository(
            localStore: localStore, accountID: account.id, syncRequester: accountSync(for: account),
            currentUser: currentUserStore.user(for: account.id),
        )
    }
}

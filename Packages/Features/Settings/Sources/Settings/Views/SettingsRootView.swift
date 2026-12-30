import SwiftUI
import VikuNavigation
import VikunjaCore

/// Settings' entry point, hosted in the app target's navigation stack.
/// Feature-local routes and cross-feature AppRoutes share the same AppRouter.
public struct SettingsRootView: View {
    private let router: AppRouter
    private let account: InstanceAccount
    private let themeStore: AppThemeStoring
    private let todayFavoritesPreference: TodayFavoritesPreference
    private let quickAddSyntaxStore: QuickAddSyntaxStore
    private let isDevBuild: Bool
    private let devBadgeStore: DevBadgeVisibilityStoring
    private let networkLoggingStore: NetworkRequestLoggingStoring
    private let whatsNewSeenVersionStore: WhatsNewSeenVersionStoring
    private let onPreviewOnboarding: () -> Void
    private let onRemoveAllConnections: () async -> Void
    private let onChangeConnection: () -> Void
    private let makeConnectionsListViewModel: () -> ConnectionsListViewModel
    private let makeConnectionFormViewModel: (ConnectionFormMode) -> ConnectionFormViewModel
    private let makeManageLabelsViewModel: () -> ManageLabelsViewModel
    private let makePendingSyncViewModel: () -> PendingSyncViewModel
    private let makeNotificationsViewModel: () -> NotificationsViewModel
    /// Built once in `init`, not lazily like `notificationsViewModelCache` —
    /// unlike Notifications, the badge toggle lives directly on this
    /// landing screen, so its view model needs to exist from the start.
    @State private var badgeViewModel: AppIconBadgeViewModel
    @State private var connectionNameRevision = 0
    /// Same reasoning as `badgeViewModel`: the "Default Project" row lives
    /// directly on this landing screen, so its view model needs to exist
    /// from the start rather than being built lazily on first visit.
    @State private var defaultProjectViewModel: DefaultProjectSettingsViewModel
    /// Same reasoning as `defaultProjectViewModel`: the "Home Screen" row
    /// lives directly on this landing screen too.
    @State private var homeSelectionViewModel: HomeSelectionSettingsViewModel

    /// `router` is owned by the app target's `MainTabView`, alongside its
    /// other tab routers, so it can push a reconnect screen onto this stack
    /// itself. `account` is the currently active connection — shown on the
    /// landing screen's "Connections" row. `themeStore` backs the
    /// "Appearance" row. `isDevBuild`/`devBadgeStore`/`networkLoggingStore`/
    /// `whatsNewSeenVersionStore`/`onPreviewOnboarding`/
    /// `onRemoveAllConnections` back the Developer
    /// section, shown only in dev builds (see `BuildConfig.isDevBuild` in
    /// the app target).
    /// `makeConnectionsListViewModel`/`makeConnectionFormViewModel`
    /// come from the app target's `AppContainer`, the only place allowed to
    /// know about the concrete `AccountStoreProtocol`/
    /// `InstanceClientFactoryProtocol` these view models need.
    public init(
        router: AppRouter,
        account: InstanceAccount,
        themeStore: AppThemeStoring,
        todayFavoritesPreference: TodayFavoritesPreference,
        quickAddSyntaxStore: QuickAddSyntaxStore,
        isDevBuild: Bool,
        devBadgeStore: DevBadgeVisibilityStoring,
        networkLoggingStore: NetworkRequestLoggingStoring,
        whatsNewSeenVersionStore: WhatsNewSeenVersionStoring,
        onPreviewOnboarding: @escaping () -> Void,
        onRemoveAllConnections: @escaping () async -> Void,
        onChangeConnection: @escaping () -> Void,
        makeConnectionsListViewModel: @escaping () -> ConnectionsListViewModel,
        makeConnectionFormViewModel: @escaping (ConnectionFormMode) -> ConnectionFormViewModel,
        makeManageLabelsViewModel: @escaping () -> ManageLabelsViewModel,
        makePendingSyncViewModel: @escaping () -> PendingSyncViewModel,
        makeNotificationsViewModel: @escaping () -> NotificationsViewModel,
        makeAppIconBadgeViewModel: @escaping () -> AppIconBadgeViewModel,
        makeDefaultProjectSettingsViewModel: @escaping () -> DefaultProjectSettingsViewModel,
        makeHomeSelectionSettingsViewModel: @escaping () -> HomeSelectionSettingsViewModel,
    ) {
        self.router = router
        self.account = account
        self.themeStore = themeStore
        self.todayFavoritesPreference = todayFavoritesPreference
        self.quickAddSyntaxStore = quickAddSyntaxStore
        self.isDevBuild = isDevBuild
        self.devBadgeStore = devBadgeStore
        self.networkLoggingStore = networkLoggingStore
        self.whatsNewSeenVersionStore = whatsNewSeenVersionStore
        self.onPreviewOnboarding = onPreviewOnboarding
        self.onRemoveAllConnections = onRemoveAllConnections
        self.onChangeConnection = onChangeConnection
        self.makeConnectionsListViewModel = makeConnectionsListViewModel
        self.makeConnectionFormViewModel = makeConnectionFormViewModel
        self.makeManageLabelsViewModel = makeManageLabelsViewModel
        self.makePendingSyncViewModel = makePendingSyncViewModel
        self.makeNotificationsViewModel = makeNotificationsViewModel
        self._badgeViewModel = State(initialValue: makeAppIconBadgeViewModel())
        self._defaultProjectViewModel = State(initialValue: makeDefaultProjectSettingsViewModel())
        self._homeSelectionViewModel = State(initialValue: makeHomeSelectionSettingsViewModel())
    }

    /// Holds the one `NotificationsViewModel` instance for this screen's
    /// lifetime, built lazily on first visit to `.notifications` — plain
    /// reference-type storage (not `@State`) so filling it while building a
    /// `.projectNotificationEvents` destination never mutates SwiftUI state
    /// mid-render. The notification list, project presets, customization, and
    /// technical details all share the same registration and saved settings:
    /// unlike `ConnectionFormView`/`ManageLabelsView`, which each get a fresh
    /// view model from their factory per push, these screens must share state
    /// without a reload. Mirrors `ProjectsRootView.overviewViewModelCache`.
    @State private var notificationsViewModelCache = NotificationsViewModelCache()

    public var body: some View {
        SettingsView(
            activeAccountName: account.displayName,
            activeAccountHost: account.displayHost,
            themeStore: themeStore,
            todayFavoritesPreference: todayFavoritesPreference,
            quickAddSyntaxStore: quickAddSyntaxStore,
            badgeViewModel: badgeViewModel,
            defaultProjectViewModel: defaultProjectViewModel,
            homeSelectionViewModel: homeSelectionViewModel,
            isDevBuild: isDevBuild,
            devBadgeStore: devBadgeStore,
            networkLoggingStore: networkLoggingStore,
            whatsNewSeenVersionStore: whatsNewSeenVersionStore,
            onPreviewOnboarding: onPreviewOnboarding,
            onRemoveAllConnections: onRemoveAllConnections,
            onChangeConnection: onChangeConnection,
            router: router,
        )
        .navigationDestination(for: SettingsRoute.self) { route in
            switch route {
            case .appearance:
                AppearancePickerView(themeStore: themeStore)
            case .quickAddMagic:
                QuickAddMagicPickerView(syntaxStore: quickAddSyntaxStore)
            case .connections:
                ConnectionsListView(
                    makeViewModel: makeConnectionsListViewModel,
                    nameRevision: connectionNameRevision,
                    onAdd: { router.push(.addConnection) },
                    onEdit: { router.push(SettingsRoute.connectionForm(.edit($0))) },
                )
            case let .connectionForm(mode):
                ConnectionFormView(
                    makeViewModel: { makeConnectionFormViewModel(mode) },
                    router: router,
                    onNameSaved: { connectionNameRevision += 1 },
                )
            case .manageLabels:
                ManageLabelsView(makeViewModel: makeManageLabelsViewModel)
            case .pendingSync:
                PendingSyncView(makeViewModel: makePendingSyncViewModel)
            case .notifications:
                NotificationsView(viewModel: cachedNotificationsViewModel(), router: router)
            case let .projectNotifications(project):
                ProjectNotificationsOverviewView(
                    viewModel: cachedNotificationsViewModel(), project: project, router: router,
                )
            case let .projectNotificationEvents(project):
                ProjectNotificationsView(viewModel: cachedNotificationsViewModel(), project: project)
            case let .projectNotificationDetails(project):
                ProjectNotificationDetailsView(viewModel: cachedNotificationsViewModel(), project: project)
            case .about:
                AboutView()
            }
        }
    }

    /// Returns the cached `NotificationsViewModel`, creating and storing one
    /// on first visit — see `notificationsViewModelCache`'s doc comment.
    private func cachedNotificationsViewModel() -> NotificationsViewModel {
        if let existing = notificationsViewModelCache.instance {
            return existing
        }
        let viewModel = makeNotificationsViewModel()
        notificationsViewModelCache.instance = viewModel
        return viewModel
    }
}

/// Backs `SettingsRootView.notificationsViewModelCache` — a class rather
/// than a struct so `@State` only needs to preserve *its identity*, mirrors
/// `ProjectsRootView.OverviewViewModelCache`.
@MainActor
private final class NotificationsViewModelCache {
    var instance: NotificationsViewModel?
}

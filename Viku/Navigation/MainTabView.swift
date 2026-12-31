import CalendarFeature
import Home
import Kanban
import Projects
import Search
import Settings
import SwiftUI
import Tasks
import VikuDesignSystem
import VikuNavigation
import VikunjaCore
import VikunjaPersistence
import VikuUI

/// The app's main navigation shell once a connection exists: a floating,
/// Liquid Glass tab bar (the default look for `TabView` on iOS 26+) with one
/// independent `NavigationStack` per tab, each owned by its own feature
/// module. `Search` uses the dedicated `.search` tab role, which renders it as
/// a separated glass pill instead of grouping it with the others. Since the
/// iOS 27 SDK that role alone leaves the tab inline in the bar;
/// `.tabViewSearchActivation(.searchTabSelection)` restores the separated
/// pill while keeping the tab's search behavior. The
/// quick-add button is a plain `.overlay`, not `.tabViewBottomAccessory` —
/// that API always paints a system glass background behind its content and
/// centers it over the tab bar, which can't be suppressed or anchored to a
/// corner, so it can't match the mockup's bare floating FAB.
struct MainTabView: View {
    let account: InstanceAccount
    let container: AppContainer
    /// Called after `Settings`' connection screens make a change that may
    /// have altered which account is active (switching, deleting the active
    /// one, or renaming it) — `RootView` re-reads the active account. A changed
    /// account ID or accepted credential revision rebuilds the shell; a name
    /// change preserves navigation. Dropping the last connection surfaces here too: the
    /// re-read comes back `nil` and `RootView` falls back to onboarding.
    let onAccountsChanged: () -> Void
    /// Requests the onboarding preview from Settings' Developer section.
    let onPreviewOnboarding: () -> Void
    /// Preserves the main-actor isolation of the root's account switch callback.
    let activateWidgetAccount: @MainActor (UUID) async throws -> Void

    @Environment(\.vikuPalette) private var palette

    @State private var selection: AppTab = .home
    @State private var isTaskSelectionActive = false
    @State private var taskDetailPresentation: TaskDetailPresentation
    @State private var taskConflictPresentation: TaskConflictPresentation
    @State private var relatedTaskPresentation: RelatedTaskPresentation

    /// Per-row pending-sync lookups for the whole shell. Kept as plain
    /// `@State` (not a shared store) because this shell is itself keyed by
    /// `.id(connectedAccount.id)`, so switching accounts already rebuilds it and
    /// restarts the observation against the new account. Injected into the
    /// environment below; the shared row views read it directly rather than
    /// every feature view model re-loading a status through its own task list.
    @State private var pendingSyncStatuses: [SyncItemKey: SyncItemStatus] = [:]
    /// Start hidden until the path monitor reports a real status. This avoids
    /// briefly showing offline queue markers during the monitor's startup.
    @State private var isOnline = true

    // One `AppRouter` per tab stack: the tab's `NavigationStack` binds to its
    // `path` and it's placed in that stack's environment, so any screen inside
    // - across feature module boundaries - navigates by pushing an `AppRoute`.
    // Held in `@State` (stable across `body` re-evaluation, like the view
    // models below) and rebuilt on account switch via `.id(connectedAccount.id)`.
    @State private var homeRouter: AppRouter
    @State private var projectsRouter: AppRouter
    @State private var calendarRouter: AppRouter
    @State private var searchRouter: AppRouter
    /// Owned here rather than by `SettingsRootView` itself (see that type's
    /// doc comment) so a session-expiry prompt on any tab can push straight
    /// to the reconnect screen on this one.
    @State private var settingsRouter: AppRouter
    @State private var isShowingAccountSwitcher = false
    @State private var switchedConnection: SwitchedConnection?
    @State private var removedActiveConnection = false
    @State private var pendingConnectionRoute: AppRoute?
    @State private var connectionFormReturn: (router: AppRouter, depth: Int)?
    @State private var connectionNameRevision = 0
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Drives the "your session expired" alert — set either from
    /// `account.needsReauthentication` already being true when this shell
    /// appears (the account was flagged on a previous launch, before there
    /// was a screen up to react live) or from `sessionExpiryCenter` firing
    /// while this shell is already on screen.
    @State private var isShowingSessionExpiredAlert = false

    // Each tab's root view model is built once, here, and held for the life of
    // this shell (which is itself keyed `.id(connectedAccount.id)`, so switching
    // account still rebuilds them). Building them inside `body` instead meant a
    // fresh, empty view model on every `body` re-evaluation — and `body` re-runs
    // on every tab switch as soon as anything reads `selection` (the haptic
    // tick) — which flashed a loading spinner on the tab being switched to.
    @State private var todayViewModel: TodayViewModel
    @State private var projectsViewModel: ProjectsListViewModel
    @State private var calendarViewModel: CalendarViewModel
    @State private var searchViewModel: SearchViewModel
    @State private var defaultProjectViewModel: DefaultProjectSettingsViewModel

    init(
        account: InstanceAccount,
        container: AppContainer,
        onAccountsChanged: @escaping () -> Void,
        onPreviewOnboarding: @escaping () -> Void,
        activateWidgetAccount: @escaping @MainActor (UUID) async throws -> Void,
    ) {
        self.account = account
        self.container = container
        self.onAccountsChanged = onAccountsChanged
        self.onPreviewOnboarding = onPreviewOnboarding
        self.activateWidgetAccount = activateWidgetAccount
        let presentation = TaskDetailPresentation()
        _taskDetailPresentation = State(initialValue: presentation)
        let conflicts = TaskConflictPresentation()
        _taskConflictPresentation = State(initialValue: conflicts)
        let relatedTasks = RelatedTaskPresentation { draft in
            container.makeRelatedTaskViewModel(draft: draft, account: account)
        }
        _relatedTaskPresentation = State(initialValue: relatedTasks)
        let handleTabRoute = { (route: AppRoute) in
            presentation.handleTabRoute(route) || conflicts.handleTabRoute(route)
                || relatedTasks.handleTabRoute(route)
        }
        _homeRouter = State(initialValue: AppRouter(handleAppRoute: handleTabRoute))
        _projectsRouter = State(initialValue: AppRouter(handleAppRoute: handleTabRoute))
        _calendarRouter = State(initialValue: AppRouter(handleAppRoute: handleTabRoute))
        _searchRouter = State(initialValue: AppRouter(handleAppRoute: handleTabRoute))
        _settingsRouter = State(initialValue: AppRouter(handleAppRoute: handleTabRoute))
        _todayViewModel = State(initialValue: container.makeTodayViewModel(account: account))
        _projectsViewModel = State(initialValue: container.makeProjectsListViewModel(account: account))
        _calendarViewModel = State(initialValue: container.makeCalendarViewModel(account: account))
        _searchViewModel = State(initialValue: container.makeSearchViewModel(account: account))
        _defaultProjectViewModel = State(initialValue: container.makeDefaultProjectSettingsViewModel(account: account))
    }

    private var selectedTabRouter: AppRouter {
        switch selection {
        case .home: homeRouter
        case .projects: projectsRouter
        case .calendar: calendarRouter
        case .search: searchRouter
        case .settings: settingsRouter
        }
    }

    private func showAccountSwitcher() {
        guard connectionFormReturn == nil else { return }
        isShowingAccountSwitcher = true
    }

    private func openConnectionForm(_ route: AppRoute) {
        guard pendingConnectionRoute == nil else { return }
        pendingConnectionRoute = route
        isShowingAccountSwitcher = false
    }

    private func accountSwitcherDismissed() {
        if let route = pendingConnectionRoute {
            pendingConnectionRoute = nil
            let router = selectedTabRouter
            connectionFormReturn = (router, router.path.count)
            router.push(route)
        } else if removedActiveConnection {
            removedActiveConnection = false
            onAccountsChanged()
        } else if let connection = switchedConnection {
            switchedConnection = nil
            onAccountsChanged()
            // Shown only now because the sheet would cover the root toast host.
            container.toastCenter.show(
                connection.confirmationMessage,
                style: .success,
                leadingContent: AccountAvatarView(
                    userDisplayName: connection.userDisplayName, avatar: connection.avatar, style: .tab,
                ),
            )
        }
    }

    private func connectionNameSaved() {
        connectionNameRevision += 1
    }

    var body: some View {
        @Bindable var taskDetailPresentation = taskDetailPresentation
        @Bindable var taskConflictPresentation = taskConflictPresentation
        @Bindable var relatedTaskPresentation = relatedTaskPresentation
        TabView(selection: $selection) {
            Tab(AppTab.home.title, systemImage: AppTab.home.systemImage, value: .home) {
                NavigationStack(path: $homeRouter.path) {
                    HomeRootView(
                        viewModel: todayViewModel,
                        taskSortStore: container.taskSortStore,
                        favoritesPreference: container.todayFavoritesPreference,
                    )
                    .appDestinations(
                        container: container, account: account, onAccountsChanged: onAccountsChanged,
                        onConnectionNameSaved: connectionNameSaved,
                    )
                    .background { TabBarEntrance() }
                }
                .environment(homeRouter)
            }

            Tab(AppTab.projects.title, systemImage: AppTab.projects.systemImage, value: .projects) {
                NavigationStack(path: $projectsRouter.path) {
                    ProjectsRootView(
                        viewModel: projectsViewModel,
                        makeOverviewViewModel: { node in
                            container.makeProjectOverviewViewModel(node: node, account: account)
                        },
                        makeKanbanBoardViewModel: { project in
                            container.makeKanbanBoardViewModel(project: project, account: account)
                        },
                        makeCreateProjectViewModel: { parentProjectID in
                            container.makeCreateProjectViewModel(parentProjectID: parentProjectID, account: account)
                        },
                        makeEditProjectViewModel: { project in
                            container.makeEditProjectViewModel(project: project, account: account)
                        },
                        makeRenameFilterViewModel: { project in
                            container.makeRenameFilterViewModel(project: project, account: account)
                        },
                    )
                    .appDestinations(
                        container: container, account: account, onAccountsChanged: onAccountsChanged,
                        onConnectionNameSaved: connectionNameSaved,
                    )
                }
                .environment(projectsRouter)
            }

            Tab(AppTab.calendar.title, systemImage: AppTab.calendar.systemImage, value: .calendar) {
                NavigationStack(path: $calendarRouter.path) {
                    CalendarRootView(viewModel: calendarViewModel)
                        .appDestinations(
                            container: container, account: account, onAccountsChanged: onAccountsChanged,
                            onConnectionNameSaved: connectionNameSaved,
                        )
                }
                .environment(calendarRouter)
            }

            Tab(value: AppTab.settings) {
                NavigationStack(path: $settingsRouter.path) {
                    SettingsRootView(
                        router: settingsRouter,
                        account: account,
                        themeStore: container.themeCenter,
                        todayFavoritesPreference: container.todayFavoritesPreference,
                        quickAddSyntaxStore: container.quickAddSyntaxStore(account: account),
                        isDevBuild: BuildConfig.isDevBuild,
                        devBadgeStore: container.devToolsCenter,
                        networkLoggingStore: container.devToolsCenter,
                        whatsNewSeenVersionStore: container.whatsNewSeenVersionStore,
                        onPreviewOnboarding: onPreviewOnboarding,
                        onRemoveAllConnections: {
                            await container.removeAllConnections()
                            onAccountsChanged()
                        },
                        onChangeConnection: showAccountSwitcher,
                        makeConnectionFormViewModel: { mode in
                            container.makeConnectionFormViewModel(mode: mode, onActiveAccountChanged: onAccountsChanged)
                        },
                        makeManageLabelsViewModel: {
                            container.makeManageLabelsViewModel(account: account)
                        },
                        makePendingSyncViewModel: {
                            container.makePendingSyncViewModel(account: account)
                        },
                        makeNotificationsViewModel: {
                            container.makeNotificationsViewModel(account: account)
                        },
                        makeAppIconBadgeViewModel: {
                            container.makeAppIconBadgeViewModel()
                        },
                        makeDefaultProjectSettingsViewModel: { defaultProjectViewModel },
                        makeHomeSelectionSettingsViewModel: {
                            container.makeHomeSelectionSettingsViewModel(account: account)
                        },
                    )
                    .appDestinations(
                        container: container, account: account, onAccountsChanged: onAccountsChanged,
                        onConnectionNameSaved: connectionNameSaved,
                    )
                }
                .environment(settingsRouter)
            } label: {
                ProfileTabLabel(
                    displayName: defaultProjectViewModel.accountDisplayName ?? account.username ?? account.displayName,
                    avatar: defaultProjectViewModel.accountAvatar,
                )
            }
            .accessibilityIdentifier(ProfileTabHold.tabIdentifier)

            Tab(value: AppTab.search, role: .search) {
                NavigationStack(path: $searchRouter.path) {
                    SearchRootView(viewModel: searchViewModel)
                        .appDestinations(
                            container: container, account: account, onAccountsChanged: onAccountsChanged,
                            onConnectionNameSaved: connectionNameSaved,
                        )
                }
                .environment(searchRouter)
            }
        }
        .background {
            ProfileTabHold {
                guard !isShowingAccountSwitcher, connectionFormReturn == nil else { return }
                container.hapticCenter.play(.light)
                showAccountSwitcher()
            }
        }
        .onPreferenceChange(TaskBulkSelectionActiveKey.self) { isTaskSelectionActive = $0 }
        .task(id: account) {
            guard account.authMethod != .apiToken else { return }
            let canRefresh = !account.needsReauthentication
            await defaultProjectViewModel.loadAvatar(
                username: canRefresh ? account.username : nil,
                resolveUsername: canRefresh,
            )
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewSearchActivation(.searchTabSelection)
        .tint(palette.brand)
        // A light selection tick whenever the active tab changes — including a
        // programmatic switch from a `viku://` deep link. Doesn't fire on
        // first render, or on re-tapping the current tab (which pops to root
        // rather than changing `selection`). Reading `selection` here (like the
        // old `.vikuHaptic(trigger:)`) makes `body` re-run on every tab
        // switch; that's only cheap because the tab view models are now held in
        // `@State` rather than rebuilt inside `body`.
        .onChange(of: selection) { _, _ in
            container.hapticCenter.play(.selection)
        }
        // Covers the account already being flagged when this shell appears
        // (set on a previous launch, or by a request that failed before this
        // view existed) — `sessionExpiryCenter`'s `.onChange` below covers a
        // refresh that fails while the shell is already up.
        .onAppear {
            if account.needsReauthentication {
                isShowingSessionExpiredAlert = true
            }
        }
        .onChange(of: container.sessionExpiryCenter.expiredAccountID) { _, expiredAccountID in
            guard expiredAccountID == account.id else { return }
            isShowingSessionExpiredAlert = true
            container.sessionExpiryCenter.acknowledge()
        }
        // A tapped toast (e.g. "Task created") publishes its `ToastAction`
        // here rather than navigating itself - `ToastCenter` lives in
        // `VikuDesignSystem`, which has no notion of `AppRoute`/`AppRouter`.
        // This is the one place that knows both the active tab and all four
        // `AppRouter`s, so it's the one place that can translate the action
        // into a push onto the right stack.
        .onChange(of: container.toastCenter.tappedAction) { _, action in
            guard let action else { return }
            navigate(to: action)
            container.toastCenter.acknowledgeTappedAction()
        }
        .onChange(of: container.deepLinkRouter.pending) { _, link in
            Task { await handleTaskDeepLink(link) }
        }
        .task {
            await handleTaskDeepLink(container.deepLinkRouter.pending)
        }
        .task(id: container.deepLinkRouter.pending) {
            let link = container.deepLinkRouter.pending
            await handleProjectWidgetLink(link)
            await handleTaskWidgetLink(link)
        }
        // Keeps the row indicators live for as long as this shell is up:
        // a queued edit shows up on enqueue and disappears the moment its
        // drain succeeds. Cancelled automatically on account switch, since
        // `RootView` rebuilds this view keyed by the whole account value.
        .task {
            await observePendingSyncStatuses()
        }
        .task {
            let updates = await container.reachabilityMonitor.reachabilityUpdates()
            for await reachable in updates {
                isOnline = reachable
            }
        }
        .modifier(sessionExpiryAlert(isActive: taskDetailPresentation.flow == nil))
        .overlay(alignment: .topTrailing) {
            if BuildConfig.isDevBuild, container.devToolsCenter.isDevBadgeVisible {
                Text(verbatim: "DEV")
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Color.orange, in: Circle())
                    .padding(VikuSpacing.md)
                    .modifier(ArrivesWithTabBar())
            }
        }
        .overlay(alignment: .bottomTrailing) {
            QuickAddOverlay(
                container: container,
                account: account,
                showsButton: selection != .settings && selection != .search && !isTaskSelectionActive
                    && connectionFormReturn == nil,
                isTaskDetailVisible: taskDetailPresentation.flow != nil,
                handlesDeepLinks: taskDetailPresentation.flow == nil,
            )
            .padding(.trailing, VikuSpacing.md)
            .padding(.bottom, VikuSpacing.xxl + VikuSpacing.lg)
            .modifier(ArrivesWithTabBar())
        }
        .background {
            TaskDetailPresenter(
                flow: taskDetailPresentation.flow,
                onDismiss: {
                    taskDetailPresentation.flow = nil
                    openProjectAfterTaskDetail()
                },
                content: taskDetailCover,
            )
        }
        .onChange(of: connectionFormReturn?.router.path.count) { _, depth in
            guard let depth, let connectionFormReturn, depth <= connectionFormReturn.depth else { return }
            self.connectionFormReturn = nil
            showAccountSwitcher()
        }
        .sheet(isPresented: $isShowingAccountSwitcher, onDismiss: accountSwitcherDismissed) {
            NavigationStack {
                ConnectionsListView(
                    makeViewModel: {
                        container.makeConnectionsListViewModel { connection in
                            switchedConnection = connection
                            isShowingAccountSwitcher = false
                        }
                    },
                    nameRevision: connectionNameRevision,
                    makeConnectionFormViewModel: { mode in
                        // Let the sheet close before the shell under it is
                        // rebuilt or gives way to onboarding.
                        container.makeConnectionFormViewModel(mode: mode) {
                            removedActiveConnection = true
                            isShowingAccountSwitcher = false
                        }
                    },
                    onAdd: { openConnectionForm(.addConnection) },
                    onEdit: { openConnectionForm(.editConnection($0)) },
                )
            }
            .presentationDetents(verticalSizeClass != .compact && !dynamicTypeSize.isAccessibilitySize
                ? [.medium, .large] : [.large])
            .vikuNativeSheetAppearance()
        }
        .sheet(item: $taskConflictPresentation.request) { request in
            ConflictResolutionSheet(
                request: request, container: container, account: account, onAccountsChanged: onAccountsChanged,
            )
        }
        .sheet(item: $relatedTaskPresentation.request) { request in
            QuickAddSheetView(viewModel: request.viewModel)
                .vikuNativeSheetAppearance()
        }
        .environment(\.pendingSyncStatuses, pendingSyncStatuses)
        .environment(\.vikuIsOnline, isOnline)
    }

    /// Hosted by UIKit, so it carries the environment the tab shell would
    /// otherwise pass down implicitly.
    private func taskDetailCover(_ flow: TaskDetailPresentation.Flow) -> some View {
        TaskDetailCover(flow: flow, container: container, account: account, onAccountsChanged: onAccountsChanged) {
            taskDetailPresentation.flow = nil
        }
        .modifier(sessionExpiryAlert(isActive: true))
        .overlay {
            QuickAddOverlay(
                container: container,
                account: account,
                showsButton: false,
                isTaskDetailVisible: true,
                handlesDeepLinks: true,
            )
        }
        .environment(\.pendingSyncStatuses, pendingSyncStatuses)
        .environment(\.vikuIsOnline, isOnline)
        .environment(\.vikuPalette, palette)
        .preferredColorScheme(container.themeCenter.colorScheme)
        #if DEBUG
        .modifier(UITestPresentationModifier())
        #endif
    }

    private func openProjectAfterTaskDetail() {
        guard let project = taskDetailPresentation.projectAfterDismissal else { return }
        taskDetailPresentation.projectAfterDismissal = nil
        openProject(project)
    }

    private func openProject(_ project: Project) {
        selection = .projects

        let route = AppRoute.projectOverview(project)
        guard !projectsRouter.isShowing(route) else { return }
        if let node = projectNode(withID: project.id, in: projectsViewModel.rootNodes) {
            let projectsRoute = ProjectsRoute.projectOverview(node)
            if !projectsRouter.isShowing(projectsRoute) {
                projectsRouter.push(projectsRoute)
            }
        } else {
            projectsRouter.push(route)
        }
    }

    private func projectNode(withID id: EntityID, in nodes: [ProjectNode]) -> ProjectNode? {
        for node in nodes {
            if node.id == id {
                return node
            }
            if let match = projectNode(withID: id, in: node.children) {
                return match
            }
        }
        return nil
    }

    private func sessionExpiryAlert(isActive: Bool) -> SessionExpiryAlert {
        SessionExpiryAlert(
            accountName: account.displayName,
            isPresented: Binding(
                get: { isActive && isShowingSessionExpiredAlert },
                set: {
                    if isActive {
                        isShowingSessionExpiredAlert = $0
                    }
                },
            ),
            onSignIn: {
                taskDetailPresentation.flow = nil
                selection = .settings
                settingsRouter.push(SettingsRoute.connectionForm(.edit(account)))
            },
        )
    }

    /// Consumes the account's pending-sync snapshots until this shell goes
    /// away. Best effort by design: if the observation itself fails there's
    /// nothing actionable to show for it (the row indicators are a hint, not
    /// the sync mechanism), so the last good snapshot simply stays in place.
    private func observePendingSyncStatuses() async {
        let updates = await container.pendingSyncStatusUpdates(account: account)
        do {
            for try await statuses in updates {
                pendingSyncStatuses = statuses
            }
        } catch is CancellationError {
            // Expected: the tab shell was torn down (e.g. account switch).
        } catch {
            // Leave the last snapshot; the next shell rebuild retries.
        }
    }

    /// Opens the task referenced by a tapped toast.
    private func navigate(to action: ToastAction) {
        switch action {
        case let .taskDetail(task, project): openTaskDetail(task, project)
        }
    }

    /// Keep Home underneath task details opened from Settings.
    private func openTaskDetail(_ task: VikunjaTask, _ project: Project) {
        if selection == .settings {
            selection = .home
        }
        _ = taskDetailPresentation.handleTabRoute(.taskDetail(task, project))
    }

    private func handleTaskWidgetLink(_ link: DeepLink?) async {
        guard case let .taskWidget(destination, accountID) = link else { return }
        let router = container.deepLinkRouter
        guard !Task.isCancelled, router.pending == link else { return }

        if let accountID, account.id != accountID {
            do {
                // The destination is consumed by the selected account's shell.
                try await activateWidgetAccount(accountID)
            } catch {
                guard !Task.isCancelled, router.pending == link else { return }
                router.clear()
                container.toastCenter.show(String(localized: "Couldn't open the widget’s connection."), style: .error)
            }
            return
        }

        switch destination {
        case .quickAdd:
            break // QuickAddOverlay consumes the destination for this account.
        case .today, .calendar:
            taskDetailPresentation.flow = nil
            selection = destination == .today ? .home : .calendar
            router.clear()
        }
    }

    private func handleProjectWidgetLink(_ link: DeepLink?) async {
        guard case let .projectWidget(id, accountID, addTask) = link else { return }
        let router = container.deepLinkRouter
        do {
            let project = try await container.resolveProjectWidgetLink(projectID: id, accountID: accountID)
            guard !Task.isCancelled, router.pending == link else { return }
            if account.id != accountID {
                // The new account's shell consumes the same link when it mounts.
                try await activateWidgetAccount(accountID)
                return
            }
            if addTask {
                router.open(.quickAdd(projectID: id, accountID: accountID))
            } else {
                if taskDetailPresentation.flow != nil {
                    taskDetailPresentation.projectAfterDismissal = project
                    taskDetailPresentation.flow = nil
                } else {
                    openProject(project)
                }
                router.clear()
            }
        } catch {
            guard !Task.isCancelled, router.pending == link else { return }
            router.clear()
            container.toastCenter.show(String(localized: "Couldn't open the widget’s project."), style: .error)
        }
    }

    /// Push notifications for a different connection prompt an account switch.
    private func handleTaskDeepLink(_ link: DeepLink?) async {
        guard case let .task(id, accountKey) = link else { return }
        defer {
            if container.deepLinkRouter.pending == link {
                container.deepLinkRouter.clear()
            }
        }

        guard accountKey == account.id.uuidString else {
            container.toastCenter.show(String(localized: "Switch accounts to open this task."), style: .info)
            return
        }

        do {
            let (task, project) = try await container.resolveTaskDeepLink(id: id, account: account)
            openTaskDetail(task, project)
        } catch {
            container.toastCenter.show(String(localized: "Couldn't open this task."), style: .error)
        }
    }
}

private struct SessionExpiryAlert: ViewModifier {
    let accountName: String
    @Binding var isPresented: Bool
    let onSignIn: () -> Void

    func body(content: Content) -> some View {
        content.alert(Text("Session Expired"), isPresented: $isPresented) {
            Button(action: onSignIn) {
                Text("Sign In Again")
            }
            Button(role: .cancel) {} label: {
                Text("Not Now")
            }
        } message: {
            Text("Your session for \"\(accountName)\" expired. Sign in again to keep using Viku.")
        }
    }
}

/// The floating quick-add button and its sheet, split out of `MainTabView` so
/// that opening/closing the sheet — and snapshotting the quick-add project
/// context on tap — only re-evaluates this small view, never `MainTabView`'s
/// body. Left in `MainTabView`, that `@State` toggle rebuilt every tab's
/// `NavigationStack` and its view models on each open, blanking whatever
/// screen was behind the sheet.
private struct QuickAddOverlay: View {
    let container: AppContainer
    let account: InstanceAccount
    /// `false` hides the floating button (e.g. on Settings) while keeping this
    /// view mounted, so the sheet and `viku://quick-add` handling still work.
    let showsButton: Bool
    /// Inside task details, quick add ignores the project context.
    let isTaskDetailVisible: Bool
    let handlesDeepLinks: Bool

    /// Wraps an already-built `QuickAddTaskViewModel` so `.sheet(item:)` can
    /// present it. Built once, synchronously, in the tap handler / deep-link
    /// handler - never inside `.sheet`'s own content closure. That used to
    /// read `container.quickAddContext.preselectedProjectID` (or a `@State`
    /// snapshot of it) lazily from inside the content closure, but SwiftUI
    /// can invoke that closure more than once for a single presentation; on
    /// a second invocation it was observed reading the project id back as
    /// `nil`, both losing quick-add's project preselection and - because the
    /// second call built a brand new `QuickAddTaskViewModel` that silently
    /// replaced the first one already bound to an already-mounted
    /// `QuickAddSheetView` - leaving the sheet stuck on its loading spinner
    /// forever (`QuickAddSheetView`'s `.task` doesn't refire just because
    /// its `viewModel` property was swapped out from under it, only on a
    /// real mount). Building the view model exactly once, up front, and
    /// handing `.sheet(item:)` the finished value sidesteps both: there's
    /// nothing left for a re-invoked closure to get wrong.
    private struct PresentedQuickAdd: Identifiable {
        let id = UUID()
        let viewModel: QuickAddTaskViewModel
    }

    @State private var presented: PresentedQuickAdd?

    var body: some View {
        Group {
            if showsButton {
                QuickAddButton {
                    presented = PresentedQuickAdd(
                        viewModel: container.makeQuickAddTaskViewModel(
                            preselectedProjectID: container.quickAddContext.preselectedProjectID,
                            preselectedProject: container.quickAddContext.preselectedProject,
                            account: account,
                        ),
                    )
                }
            }
        }
        .sheet(item: $presented) { presented in
            QuickAddSheetView(viewModel: presented.viewModel)
                .vikuNativeSheetAppearance()
        }
        // A `viku://quick-add` deep link opens the same sheet. Handled
        // here, not in `MainTabView`, so reading the router doesn't rebuild
        // every tab's `NavigationStack`. `.onChange` covers a link that
        // arrives while the shell is up; `.task` covers one already parked
        // on the router when this overlay mounts (cold launch).
        .onChange(of: container.deepLinkRouter.pending) { _, link in
            handleDeepLink(link)
        }
        .onChange(of: handlesDeepLinks) { _, _ in
            handleDeepLink(container.deepLinkRouter.pending)
        }
        .task {
            handleDeepLink(container.deepLinkRouter.pending)
        }
    }

    private func handleDeepLink(_ link: DeepLink?) {
        guard handlesDeepLinks else { return }
        let projectID: Int?
        let project: Project?
        switch link {
        case let .quickAdd(id, accountID) where accountID == nil || accountID == account.id:
            projectID = id
            project = isTaskDetailVisible ? nil : container.quickAddContext.preselectedProject
        case let .taskWidget(.quickAdd, accountID) where accountID == account.id:
            projectID = nil
            project = nil
        default:
            return
        }
        presented = PresentedQuickAdd(
            viewModel: container.makeQuickAddTaskViewModel(
                preselectedProjectID: projectID.map(EntityID.remote) ?? project?.id,
                preselectedProject: project,
                account: account,
            ),
        )
        container.deepLinkRouter.clear()
    }
}

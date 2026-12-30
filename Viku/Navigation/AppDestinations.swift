import Kanban
import Onboarding
import Projects
import Settings
import SwiftUI
import Tasks
import VikuDesignSystem
import VikuNavigation
import VikunjaCore

/// Tab routers present the first task above the tabs. Routes opened from there
/// stay in the cover's stack, except for projects, which open in their tab, and
/// task conflicts, which open as a sheet above the cover.
@Observable
final class TaskDetailPresentation {
    struct Flow: Identifiable {
        let id = UUID()
        let root: AppRoute
        let router: AppRouter
        let conflicts: TaskConflictPresentation
    }

    var flow: Flow?
    var projectAfterDismissal: Project?

    func handleTabRoute(_ route: AppRoute) -> Bool {
        guard case .taskDetail = route else { return false }
        if let flow {
            flow.router.push(route)
        } else {
            let conflicts = TaskConflictPresentation()
            let router = AppRouter { [weak self] route in
                if conflicts.handleTabRoute(route) {
                    return true
                }
                guard let self, case let .projectOverview(project) = route else { return false }
                projectAfterDismissal = project
                flow = nil
                return true
            }
            flow = Flow(root: route, router: router, conflicts: conflicts)
        }
        return true
    }
}

/// Tab routers present a task or comment conflict's resolution as a sheet
/// above the screen that asked for it, rather than pushing it onto that stack.
@Observable
final class TaskConflictPresentation {
    struct Request: Identifiable {
        /// `.taskConflict` or `.commentConflict`.
        let route: AppRoute

        var id: AppRoute {
            route
        }
    }

    var request: Request?

    func handleTabRoute(_ route: AppRoute) -> Bool {
        switch route {
        case .taskConflict, .commentConflict:
            request = Request(route: route)
            return true
        default:
            return false
        }
    }
}

/// Tab routers present Quick Add for a related task as a sheet above the
/// screen whose task menu asked for it. The view model is built once, when the
/// route arrives, so a re-invoked sheet closure can't replace it mid-edit.
@Observable
final class RelatedTaskPresentation {
    struct Request: Identifiable {
        let id = UUID()
        let viewModel: QuickAddTaskViewModel
    }

    var request: Request?
    private let makeViewModel: (RelatedTaskDraft) -> QuickAddTaskViewModel

    init(makeViewModel: @escaping (RelatedTaskDraft) -> QuickAddTaskViewModel) {
        self.makeViewModel = makeViewModel
    }

    func handleTabRoute(_ route: AppRoute) -> Bool {
        guard case let .createRelatedTask(draft) = route else { return false }
        request = Request(viewModel: makeViewModel(draft))
        return true
    }
}

/// Resolves cross-feature navigation in the tab stacks and task detail cover.
extension View {
    func appDestinations(
        container: AppContainer, account: InstanceAccount, onAccountsChanged: @escaping () -> Void,
        onConnectionNameSaved: @escaping () -> Void = {},
    ) -> some View {
        navigationDestination(for: AppRoute.self) { route in
            appDestination(
                route, container: container, account: account, onAccountsChanged: onAccountsChanged,
                onConnectionNameSaved: onConnectionNameSaved,
            )
        }
    }
}

@ViewBuilder
private func appDestination(
    _ route: AppRoute, container: AppContainer, account: InstanceAccount, onAccountsChanged: @escaping () -> Void,
    onConnectionNameSaved: @escaping () -> Void = {},
) -> some View {
    switch route {
    case .addConnection:
        AddConnectionDestination(container: container, onAccountsChanged: onAccountsChanged)
    case let .editConnection(connection):
        EditConnectionDestination(
            container: container,
            account: connection,
            onAccountsChanged: onAccountsChanged,
            onNameSaved: onConnectionNameSaved,
        )
    case .documentationIndex:
        DocumentationIndexView()
    case let .documentationArticle(id):
        BundledDocumentationArticleView(articleID: id)
    case let .taskDetail(task, project):
        TaskDetailDestination(container: container, account: account, task: task, project: project)
    case let .projectOverview(project):
        ProjectOverviewDestination(container: container, account: account, project: project)
    case let .taskConflict(operationID):
        // Tab routers present this as a sheet; a stack without that handler
        // still shows the same screen.
        TaskConflictResolutionView {
            container.makeTaskConflictResolutionViewModel(operationID: operationID, account: account)
        }
    case let .commentConflict(operationID):
        CommentConflictResolutionView {
            container.makeCommentConflictResolutionViewModel(operationID: operationID, account: account)
        }
    case let .createRelatedTask(draft):
        // Tab routers present this as a sheet; a stack without that handler
        // still shows the same composer.
        RelatedTaskDestination(container: container, account: account, draft: draft)
    }
}

private struct EditConnectionDestination: View {
    let container: AppContainer
    let account: InstanceAccount
    let onAccountsChanged: () -> Void
    let onNameSaved: () -> Void
    @Environment(AppRouter.self) private var router

    var body: some View {
        ConnectionFormView(
            makeViewModel: {
                container.makeConnectionFormViewModel(mode: .edit(account), onActiveAccountChanged: onAccountsChanged)
            },
            router: router,
            onNameSaved: onNameSaved,
        )
        .toolbar(.hidden, for: .tabBar)
    }
}

private struct AddConnectionDestination: View {
    let container: AppContainer
    let onAccountsChanged: () -> Void
    @Environment(AppRouter.self) private var router

    var body: some View {
        OnboardingFlowView(
            clientFactory: container.clientFactory,
            snapshotProvider: container.syncCoordinator,
            accountStore: container.accountStore,
            makeSignInViewModel: container.makeInstanceSetupViewModel,
            appRouter: router,
            onLeave: onAccountsChanged,
        )
    }
}

/// Holds its view model in `@State` for the same reason as `TaskDetailDestination`.
private struct RelatedTaskDestination: View {
    @State private var viewModel: QuickAddTaskViewModel

    init(container: AppContainer, account: InstanceAccount, draft: RelatedTaskDraft) {
        _viewModel = State(initialValue: container.makeRelatedTaskViewModel(draft: draft, account: account))
    }

    var body: some View {
        QuickAddSheetView(viewModel: viewModel)
    }
}

struct TaskDetailCover: View {
    let flow: TaskDetailPresentation.Flow
    let container: AppContainer
    let account: InstanceAccount
    let onAccountsChanged: () -> Void
    let onClose: () -> Void
    @Environment(\.vikuPalette) private var palette

    var body: some View {
        @Bindable var router = flow.router
        @Bindable var conflicts = flow.conflicts
        NavigationStack(path: $router.path) {
            appDestination(flow.root, container: container, account: account, onAccountsChanged: onAccountsChanged)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: onClose) {
                            Image(systemName: "chevron.backward")
                        }
                        .tint(nil)
                        .accessibilityLabel(Text("Back"))
                        .accessibilityIdentifier("taskDetail.close")
                    }
                }
                .appDestinations(container: container, account: account, onAccountsChanged: onAccountsChanged)
        }
        .environment(router)
        // Presented above the tab view, so it doesn't inherit its brand tint.
        .tint(palette.brand)
        .toastHost(container.toastCenter)
        // The tab shell's sheet can't present over this UIKit-hosted cover.
        .sheet(item: $conflicts.request) { request in
            ConflictResolutionSheet(
                request: request, container: container, account: account, onAccountsChanged: onAccountsChanged,
            )
        }
    }
}

struct ConflictResolutionSheet: View {
    let request: TaskConflictPresentation.Request
    let container: AppContainer
    let account: InstanceAccount
    let onAccountsChanged: () -> Void

    var body: some View {
        appDestination(request.route, container: container, account: account, onAccountsChanged: onAccountsChanged)
            .toastHost(container.toastCenter)
            .vikuNativeSheetAppearance()
    }
}

/// Builds and holds `TaskDetailView`'s view model in `@State`, constructed
/// once in `init` rather than inline in the `.navigationDestination(for:)`
/// closure above.
///
/// `.navigationDestination(for:)`'s closure is *not* guaranteed to run only
/// once per push the way its doc comment ("keys off the stable `Hashable`
/// route value") suggests — SwiftUI re-invokes it on unrelated re-renders
/// too (confirmed via logging: a second `TaskDetailViewModel` got constructed,
/// from the route's now-stale captured `task`, mid-edit — right as the first
/// instance's own optimistic mutation triggered a re-render). Calling
/// `container.makeTaskDetailViewModel(...)` directly in that closure, as
/// before, therefore silently swapped in a brand-new, blank view model on
/// unrelated edits: the due-date/priority/label edit looked reverted (the
/// new instance was built from the stale pre-edit task) and comments/
/// attachments vanished (the new instance's own `load()`/`loadComments()`
/// never got a chance to run, since `.task` stays tied to `TaskDetailView`'s
/// position, not to which view model instance is currently passed in).
/// `@State` sidesteps this the same way `MainTabView` already does for its
/// tab view models: `initialValue` only runs the first time this identity's
/// storage is created, so later re-invocations of the closure produce new
/// `TaskDetailDestination` *values* that SwiftUI diffs against the existing
/// one at that position, reusing the already-live view model instead of
/// replacing it.
private struct TaskDetailDestination: View {
    let container: AppContainer
    let account: InstanceAccount
    @State private var viewModel: TaskDetailViewModel

    init(container: AppContainer, account: InstanceAccount, task: VikunjaTask, project: Project) {
        self.container = container
        self.account = account
        _viewModel = State(initialValue: container.makeTaskDetailViewModel(
            task: task,
            project: project,
            account: account,
        ))
    }

    var body: some View {
        TaskDetailView(viewModel: viewModel)
    }
}

/// Same fix as `TaskDetailDestination`, for the same reason: `viewModel`
/// built once in `init` and held in `@State` instead of being reconstructed
/// on every `.navigationDestination(for:)` re-invocation.
private struct ProjectOverviewDestination: View {
    let container: AppContainer
    let account: InstanceAccount
    @State private var viewModel: ProjectOverviewViewModel
    @State private var kanbanViewModel: KanbanBoardViewModel

    init(container: AppContainer, account: InstanceAccount, project: Project) {
        self.container = container
        self.account = account
        _viewModel = State(initialValue: container.makeProjectOverviewViewModel(project: project, account: account))
        _kanbanViewModel = State(initialValue: container.makeKanbanBoardViewModel(project: project, account: account))
    }

    var body: some View {
        ProjectOverviewRootView(
            viewModel: viewModel,
            kanbanViewModel: kanbanViewModel,
            makeEditProjectViewModel: { container.makeEditProjectViewModel(project: $0, account: account) },
            makeRenameFilterViewModel: { container.makeRenameFilterViewModel(project: $0, account: account) },
            makeCreateProjectViewModel: { container.makeCreateProjectViewModel(parentProjectID: $0, account: account) },
        )
    }
}

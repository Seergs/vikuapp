import Kanban
import SwiftUI
import VikuNavigation
import VikunjaCore

/// Projects' entry point for the app target: the project-list screen plus the
/// feature-local `.navigationDestination(for: ProjectsRoute.self)` for drilling
/// into a project overview. The hosting `NavigationStack` and its `AppRouter`
/// are owned by the app target (`MainTabView`); a task's detail screen is
/// reached by pushing `AppRoute.taskDetail`, resolved by the app target's
/// `.appDestinations(...)` on the same stack.
public struct ProjectsRootView: View {
    @Environment(AppRouter.self) private var router
    private let viewModel: ProjectsListViewModel
    private let makeOverviewViewModel: (ProjectNode) -> ProjectOverviewViewModel
    private let makeKanbanBoardViewModel: (Project) -> KanbanBoardViewModel
    private let makeCreateProjectViewModel: (EntityID?) -> CreateProjectViewModel
    private let makeEditProjectViewModel: (Project) -> EditProjectViewModel
    private let makeRenameFilterViewModel: (Project) -> RenameFilterViewModel

    /// The `make...ViewModel` closures come from the app target's
    /// `AppContainer`, the only place allowed to know about the concrete
    /// repositories these view models need.
    public init(
        viewModel: ProjectsListViewModel,
        makeOverviewViewModel: @escaping (ProjectNode) -> ProjectOverviewViewModel,
        makeKanbanBoardViewModel: @escaping (Project) -> KanbanBoardViewModel,
        makeCreateProjectViewModel: @escaping (EntityID?) -> CreateProjectViewModel,
        makeEditProjectViewModel: @escaping (Project) -> EditProjectViewModel,
        makeRenameFilterViewModel: @escaping (Project) -> RenameFilterViewModel,
    ) {
        self.viewModel = viewModel
        self.makeOverviewViewModel = makeOverviewViewModel
        self.makeKanbanBoardViewModel = makeKanbanBoardViewModel
        self.makeCreateProjectViewModel = makeCreateProjectViewModel
        self.makeEditProjectViewModel = makeEditProjectViewModel
        self.makeRenameFilterViewModel = makeRenameFilterViewModel
    }

    @State private var editingProject: Project?
    /// `editingProject`'s id, captured alongside it: `.sheet(item:)` clears
    /// `editingProject` to `nil` before calling `onDismiss`, so by then
    /// there's no item left to look the cached view model up by.
    @State private var editingProjectID: EntityID?
    /// A plain reference type, not `@State`, so filling the cache while
    /// building a `navigationDestination` never mutates SwiftUI state mid-
    /// render. It used to be `@State private var overviewViewModels: [Int:
    /// ProjectOverviewViewModel]`, written from that destination's own
    /// `.onAppear` - but that meant the *first* visit to a given project
    /// mutated `@State` as a side effect of the same view-graph update that
    /// was still settling the freshly-pushed `ProjectOverviewView`'s own
    /// `.onAppear` (which calls `markVisible()` for quick-add's project
    /// preselection). SwiftUI docs call mutating `@State` during a view
    /// update undefined behavior, and in practice it could win the race and
    /// clobber that mount before `markVisible()` ran, leaving quick-add
    /// falling back to the account default even while visibly on the
    /// project's page. Caching still exists to avoid losing a
    /// `ProjectOverviewViewModel`'s loaded tasks on back-navigation (see
    /// 451e893), it's just no longer state-driven.
    @State private var overviewViewModelCache = OverviewViewModelCache()
    /// Mirrors `overviewViewModelCache` for `KanbanBoardViewModel` - same
    /// reasoning: built once per project, never rebuilt by an unrelated
    /// `.navigationDestination` re-invocation.
    @State private var kanbanViewModelCache = KanbanBoardViewModelCache()

    public var body: some View {
        ProjectsView(
            viewModel: viewModel,
            makeCreateProjectViewModel: makeCreateProjectViewModel,
            makeEditProjectViewModel: makeEditProjectViewModel,
            makeRenameFilterViewModel: makeRenameFilterViewModel,
        )
        .navigationDestination(for: ProjectsRoute.self) { route in
            switch route {
            case let .projectOverview(node):
                let overviewViewModel = cachedOverviewViewModel(for: node)
                ProjectOverviewView(
                    viewModel: overviewViewModel,
                    kanbanViewModel: cachedKanbanBoardViewModel(for: node.project),
                    onSelectSubproject: { router.push(ProjectsRoute.projectOverview($0)) },
                    onSelectTask: { task in router.push(.taskDetail(task, overviewViewModel.taskProject(for: task))) },
                    onCreateRelatedTask: { router.push(.createRelatedTask($0)) },
                    onEditProject: { editingProject = $0; editingProjectID = $0.id },
                    makeCreateProjectViewModel: makeCreateProjectViewModel,
                )
            }
        }
        .sheet(item: $editingProject, onDismiss: {
            Task {
                if let id = editingProjectID {
                    await overviewViewModelCache.storage[id]?.load()
                }
            }
        }, content: { project in
            if project.kind == .savedFilter {
                RenameFilterSheetView(makeViewModel: { makeRenameFilterViewModel(project) })
                    .vikuNativeSheetAppearance()
                    .presentationCompactAdaptation(.sheet)
            } else {
                EditProjectSheetView(makeViewModel: { makeEditProjectViewModel(project) })
                    .vikuNativeSheetAppearance()
                    .presentationCompactAdaptation(.sheet)
            }
        })
    }

    /// Returns this project's cached `ProjectOverviewViewModel`, creating and
    /// storing one on first visit. A plain function call (not a statement
    /// mutating `@State` alongside building the destination view) so it's a
    /// valid `ViewBuilder` expression and, more importantly, so filling the
    /// cache never mutates SwiftUI state mid-render - see
    /// `overviewViewModelCache`'s doc comment.
    private func cachedOverviewViewModel(for node: ProjectNode) -> ProjectOverviewViewModel {
        if let existing = overviewViewModelCache.storage[node.id] {
            return existing
        }
        let vm = makeOverviewViewModel(node)
        overviewViewModelCache.storage[node.id] = vm
        return vm
    }

    /// Returns this project's cached `KanbanBoardViewModel`, creating and
    /// storing one on first visit - mirrors `cachedOverviewViewModel(for:)`.
    private func cachedKanbanBoardViewModel(for project: Project) -> KanbanBoardViewModel {
        if let existing = kanbanViewModelCache.storage[project.id] {
            return existing
        }
        let vm = makeKanbanBoardViewModel(project)
        kanbanViewModelCache.storage[project.id] = vm
        return vm
    }
}

/// Backs `ProjectsRootView.overviewViewModelCache`. A class rather than a
/// struct so `@State` only needs to preserve *its identity* (one instance
/// for the life of the screen) - mutating `storage` doesn't go through
/// `@State`'s setter, so it never triggers a SwiftUI view update.
@MainActor
private final class OverviewViewModelCache {
    var storage: [EntityID: ProjectOverviewViewModel] = [:]
}

/// Backs `ProjectsRootView.kanbanViewModelCache` - mirrors
/// `OverviewViewModelCache`.
@MainActor
private final class KanbanBoardViewModelCache {
    var storage: [EntityID: KanbanBoardViewModel] = [:]
}

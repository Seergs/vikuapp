import Foundation
import Observation
import VikunjaCore
import VikuUI

/// Drives the Home tab: either the account's tasks across every project,
/// grouped/filtered by due date (the "Today" digest), or — when the user has
/// pinned a project/saved filter in Settings — that single project/filter's
/// own tasks instead, both rendered by `TodayView`. Unlike `Projects`'
/// screens, the digest case has no single project scoping the fetch — every
/// project's tasks are pulled and merged here.
@MainActor
@Observable
public final class TodayViewModel {
    public let bulkSelection: TaskBulkSelection
    public let overdueRescheduler: OverdueRescheduler
    public private(set) var tasks: [VikunjaTask] = []
    private var favoriteTaskIDs: Set<EntityID> = []

    var pendingFavorites: [VikunjaTask] {
        tasks.filter { !$0.isDone && favoriteTaskIDs.contains($0.id) }
    }

    /// Looked up per row for the project color dot + name, since a task only
    /// carries its `projectID`.
    public private(set) var projectsByID: [EntityID: Project] = [:]
    public private(set) var loadState: ScreenLoadState<Void> = .idle
    /// The pinned project/saved filter, or `nil` for the default "Today"
    /// digest. Seeded from `homeSelectionCache` at init so `title` resolves
    /// instantly, then kept in sync with the server by every `load()` —
    /// including clearing it back to `nil` if the pin no longer exists (see
    /// `load()`).
    public private(set) var pinnedSelection: CachedHomeSelection?
    /// Every project on the instance, for the "Move to Project" picker —
    /// loaded lazily via `loadMoveCandidates()` rather than alongside
    /// `load()`, since most visits to this screen never open that picker.
    public private(set) var allProjects: [Project] = []
    /// Every label on the instance, for the label picker sheet - loaded
    /// lazily via `loadAllLabels()`, mirroring `allProjects`.
    public private(set) var labelCatalog = LabelCatalog(labels: [])
    public var allLabels: [Label] {
        labelCatalog.labels
    }

    /// Candidates for the "add relation" task picker, from the most recent
    /// `searchTasksForRelation(for:query:)` call.
    public private(set) var relationSearchResults: [VikunjaTask] = []

    public var isLoading: Bool {
        loadState == .loading || (synchronization.isPreparingInitialSnapshot && tasks.isEmpty)
    }

    /// The screen title: the pinned selection's name, or the localized
    /// "Today" when nothing is pinned. The tab's own label stays "Home"
    /// regardless (`AppTab.title`) — only the in-screen title changes.
    public var title: String {
        pinnedSelection?.title ?? String(localized: "Today", bundle: .module)
    }

    /// Keep an initial-sync failure visible even if a subsequent local
    /// invalidation successfully reads the still-empty cache.
    public var displayLoadState: ScreenLoadState<Void> {
        if isLoading {
            return .loading
        }
        if tasks.isEmpty, let message = synchronization.initialFailureMessage {
            return .failure(message)
        }
        return loadState
    }

    private let taskLoader: AccountTaskLoader
    private let mutator: TaskListMutator
    private let taskRepository: TaskRepositoryProtocol
    private let bulkUpdateRepository: TaskBulkUpdateRepositoryProtocol
    private let projectRepository: ProjectRepositoryProtocol
    private var hasRequestedLabels = false
    private var labelCatalogVersion = 0
    private let labelRepository: LabelRepositoryProtocol
    private let relationRepository: TaskRelationRepositoryProtocol
    private let toastPresenter: ToastPresenting
    private let hapticPresenter: HapticFeedbackPresenting
    private let homeSelectionCache: HomeSelectionCaching

    private let synchronization: LocalScreenSync
    private var loadVersion = 0
    private var completionState = TaskCompletionState()

    /// Finish an individual local write before allowing a bulk selection.
    var hasPendingCompletionWrites: Bool {
        completionState.hasPendingChanges
    }

    public init(
        syncTrigger: SyncTriggering,
        localData: LocalDataObserving,
        taskRepository: TaskRepositoryProtocol,
        bulkUpdateRepository: TaskBulkUpdateRepositoryProtocol,
        projectRepository: ProjectRepositoryProtocol,
        labelRepository: LabelRepositoryProtocol,
        relationRepository: TaskRelationRepositoryProtocol,
        toastPresenter: ToastPresenting,
        hapticPresenter: HapticFeedbackPresenting = NoopHapticFeedback(),
        homeSelectionCache: HomeSelectionCaching = NoopHomeSelectionCaching(),
    ) {
        self.bulkSelection = TaskBulkSelection(toastPresenter: toastPresenter)
        self.overdueRescheduler = OverdueRescheduler(toastPresenter: toastPresenter)
        self.synchronization = LocalScreenSync(
            trigger: syncTrigger, localData: localData, toastPresenter: toastPresenter,
        )
        self.taskLoader = AccountTaskLoader(
            taskRepository: taskRepository,
            projectRepository: projectRepository,
        )
        self.mutator = TaskListMutator(
            repository: taskRepository,
            toastPresenter: toastPresenter,
            hapticPresenter: hapticPresenter,
            errorMessage: { ($0 as? VikunjaError)?.displayMessage ?? $0.localizedDescription },
        )
        self.taskRepository = taskRepository
        self.bulkUpdateRepository = bulkUpdateRepository
        self.projectRepository = projectRepository
        self.labelRepository = labelRepository
        self.relationRepository = relationRepository
        self.toastPresenter = toastPresenter
        self.hapticPresenter = hapticPresenter
        self.homeSelectionCache = homeSelectionCache
        self.pinnedSelection = homeSelectionCache.cachedHomeSelection()
    }

    /// Skips the `.loading` transition when there's already loaded content
    /// (i.e. this is a pull-to-refresh): swapping the list out for a
    /// spinner mid-refresh would tear down the `List` that owns the
    /// in-flight `.refreshable` task, cancelling its request underneath it.
    public func load() async {
        guard !Task.isCancelled else { return }
        loadVersion += 1
        let version = loadVersion
        let hadContent = loadState == .loaded
        if !hadContent {
            loadState = .loading
        }
        do {
            try Task.checkCancellation()
            if let pinned = homeSelectionCache.cachedHomeSelection() {
                try await loadPinned(pinned, version: version)
            } else {
                try await loadDigest(version: version)
                try Task.checkCancellation()
                guard version == loadVersion else { return }
                pinnedSelection = nil
            }
            try Task.checkCancellation()
            guard version == loadVersion else { return }
            loadState = .loaded
        } catch {
            guard version == loadVersion else { return }
            if error is CancellationError || Task.isCancelled {
                loadState = hadContent ? .loaded : .idle
                return
            }
            let message = (error as? VikunjaError)?.displayMessage ?? error.localizedDescription
            if hadContent {
                toastPresenter.show(message, style: .error)
            } else {
                loadState = .failure(message)
            }
        }
    }

    private func loadDigest(version: Int) async throws {
        let result = try await taskLoader.loadAllTasks()
        let favorites = try await loadFavorites(in: result.projectsByID)
        await loadRequestedLabels()
        try Task.checkCancellation()
        guard version == loadVersion else { return }
        projectsByID = result.projectsByID
        var digestTasks = result.tasks
        if let favorites {
            favoriteTaskIDs = Set(favorites.map(\.id))
            // The main copy carries any optimistic edits. Favorites can also
            // supply a task if reading its owning project's list failed.
            var loadedIDs = Set(digestTasks.map(\.id))
            digestTasks.append(contentsOf: favorites.filter { loadedIDs.insert($0.id).inserted })
        }
        tasks = completionState.applying(to: digestTasks)
    }

    private func loadFavorites(in projects: [EntityID: Project]) async throws -> [VikunjaTask]? {
        guard let favorites = projects.values.first(where: { $0.kind == .favorites }) else { return [] }
        do {
            return try await taskRepository.fetchTasks(projectID: favorites.id)
        } catch {
            if error is CancellationError || Task.isCancelled {
                throw CancellationError()
            }
            // A failed read is not evidence that the user removed all favorites.
            return nil
        }
    }

    /// Loads `pinned`'s own tasks via `fetchTasks(projectID:)`, verified to
    /// resolve a saved filter's negative id to that filter's conditions
    /// server-side, the same call a real project's id makes.
    ///
    /// Re-validates the pin against a fresh `fetchProjects()` first, since
    /// the pinned project/filter can have been deleted since it was chosen:
    /// if it's gone, the pin is cleared, a one-time warning toast fires, and
    /// this falls back to the Today digest instead of leaving the screen
    /// stuck trying to fetch a project that no longer exists. If it's still
    /// there but renamed/recolored, the cache is refreshed to match so the
    /// Settings row and this screen's title stay current.
    private func loadPinned(_ pinned: CachedHomeSelection, version: Int) async throws {
        let projects = try await projectRepository.fetchProjects()
        try Task.checkCancellation()
        guard version == loadVersion else { return }
        guard let current = projects.first(where: { $0.id.remoteValue == pinned.id }) else {
            // An empty, not-yet-downloaded cache cannot invalidate a saved pin.
            guard try await synchronization.hasInitialSnapshot() else { return }
            try Task.checkCancellation()
            guard version == loadVersion else { return }
            homeSelectionCache.setCachedHomeSelection(nil)
            pinnedSelection = nil
            toastPresenter.show(
                String(
                    localized: "\"\(pinned.title)\" is no longer available. Showing Today instead.",
                    bundle: .module,
                ),
                style: .error,
            )
            try await loadDigest(version: version)
            return
        }

        let fetchedTasks = try await taskRepository.fetchTasks(projectID: .remote(pinned.id))
        await loadRequestedLabels()
        try Task.checkCancellation()
        guard version == loadVersion else { return }
        let refreshed = CachedHomeSelection(
            id: current.id.remoteValue ?? pinned.id, title: current.title, hexColor: current.hexColor,
            kind: current.kind,
        )
        if refreshed != pinned {
            homeSelectionCache.setCachedHomeSelection(refreshed)
        }
        pinnedSelection = refreshed
        favoriteTaskIDs = []
        // Keep local projects available for task navigation and presentation.
        projectsByID = Dictionary(
            uniqueKeysWithValues: projects.map { ($0.id, $0) },
        )
        tasks = completionState.applying(to: fetchedTasks)
    }

    /// Flips a task's completion state, persists the change, and rolls the
    /// local flip back if the server rejects it — so a failed request never
    /// leaves the row showing a state the server doesn't actually have.
    public func toggleDone(_ task: VikunjaTask) async {
        guard !bulkSelection.isSelecting, !bulkSelection.isPerformingAction,
              let index = tasks.firstIndex(where: { $0.id == task.id }),
              tasks[index].isDone == task.isDone else { return }
        let original = tasks[index]
        guard let flipped = completionState.begin(original) else { return }
        loadVersion += 1
        tasks[index] = flipped
        let result = await mutator.persistToggleDone(flipped: flipped, original: original)
        // A read started before the local write finished may still contain
        // the old completion value, even after its pending overlay is removed.
        loadVersion += 1
        completionState.resolve(result, in: &tasks)
    }

    /// Sets a task's priority, persists the change, and rolls the local edit
    /// back if the server rejects it - mirrors `toggleDone(_:)`.
    public func setPriority(_ task: VikunjaTask, to priority: VikunjaTask.Priority) async {
        loadVersion += 1
        guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        var updated = task
        updated.priority = priority
        tasks[index] = updated
        let result = await mutator.persistSetPriority(updated: updated, original: task)
        acceptMutationResult(result, replacing: updated)
    }

    /// Sets (or clears, via `nil`) a task's due date, persists the change,
    /// and rolls the local edit back if the server rejects it - mirrors
    /// `setPriority(_:to:)`. Clearing the date doesn't need to drop the row
    /// explicitly: `TodaySection.sections(from:filter:)` already excludes
    /// undated tasks, so the row disappears on the next re-render.
    public func setDueDate(_ task: VikunjaTask, to dueDate: Date?) async {
        loadVersion += 1
        guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        var updated = task
        updated.dueDate = dueDate
        tasks[index] = updated
        let result = await mutator.persistSetDueDate(updated: updated, original: task)
        acceptMutationResult(result, replacing: updated)
    }

    /// Adds or removes `label` from `task`, persists the change, and rolls
    /// the local edit back if the server rejects it - mirrors
    /// `setPriority(_:to:)`. Task labels are read-only through the plain
    /// task update endpoint, so this routes through the label repository
    /// rather than `mutator.persistSetPriority`'s `repository.update(_:)`.
    public func toggleLabel(_ task: VikunjaTask, _ label: Label) async {
        let label = labelCatalog.canonicalLabel(label)
        loadVersion += 1
        guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        let original = tasks[index]
        var updated = original
        let isAdding = !updated.labels.contains { labelCatalog.canonicalID(for: $0.id) == label.id }
        if isAdding {
            updated.labels.append(label)
        } else {
            updated.labels.removeAll { labelCatalog.canonicalID(for: $0.id) == label.id }
        }
        tasks[index] = updated
        let result = await mutator.persistToggleLabel(
            updated: updated, original: original, label: label, isAdding: isAdding, labelRepository: labelRepository,
        )
        acceptMutationResult(result, replacing: updated)
    }

    /// Loads every label on the instance, for the label picker sheet.
    /// Failures leave `allLabels` at whatever it already was, mirroring
    /// `loadMoveCandidates()`.
    public func loadAllLabels() async {
        hasRequestedLabels = true
        labelCatalogVersion += 1
        let version = labelCatalogVersion
        if let catalog = try? await labelRepository.fetchLabelCatalog(), version == labelCatalogVersion {
            labelCatalog = catalog
        }
    }

    private func loadRequestedLabels() async {
        if hasRequestedLabels {
            await loadAllLabels()
        }
    }

    /// Creates a new label on the instance and attaches it to `task` -
    /// mirrors `TaskDetailViewModel.createAndAddLabel(title:hexColor:)`.
    @discardableResult
    public func createAndAddLabel(_ task: VikunjaTask, title: String, hexColor: String) async -> Label? {
        guard let created = try? await labelRepository.create(Label(id: 0, title: title, hexColor: hexColor)) else {
            return nil
        }
        labelCatalogVersion += 1
        labelCatalog.labels.append(created)
        await toggleLabel(task, created)
        await loadAllLabels()
        let canonical = labelCatalog.canonicalLabel(created)
        let attached = tasks.first(where: { $0.id == task.id })?.labels.contains {
            labelCatalog.canonicalID(for: $0.id) == canonical.id
        } ?? false
        return attached ? canonical : nil
    }

    /// Searches every task the account can see for the "add relation" task
    /// picker, excluding `task` itself and anything it's already related to
    /// - mirrors `TaskDetailViewModel.searchTasksForRelation(query:)`. An
    /// empty or all-whitespace query falls back to
    /// `loadRelationSuggestions(for:)` rather than clearing the results, so
    /// the picker never shows a blank list just because the user cleared
    /// their search. Failures leave `relationSearchResults` empty rather
    /// than surfacing an error - the sheet just shows no candidates.
    public func searchTasksForRelation(for task: VikunjaTask, query: String) async {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            await loadRelationSuggestions(for: task)
            return
        }
        let results = await (try? taskRepository.searchTasks(query: query)) ?? []
        relationSearchResults = results.filter { $0.id != task.id }
    }

    /// Populates `relationSearchResults` with `task`'s own project's other
    /// tasks before the user has typed anything - mirrors
    /// `TaskDetailViewModel.loadRelationSuggestions()`.
    public func loadRelationSuggestions(for task: VikunjaTask) async {
        let results = await (try? taskRepository.fetchTasks(projectID: task.projectID)) ?? []
        relationSearchResults = results.filter { $0.id != task.id }
    }

    /// Adds `relation` under `kind` to `task`, optimistically updating the
    /// row (so its link glyph appears immediately) and rolling back if the
    /// server rejects it - mirrors `TaskDetailViewModel.addRelation(_:kind:)`.
    public func addRelation(_ relation: TaskRelation, kind: RelationKind, to task: VikunjaTask) async {
        loadVersion += 1
        guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        let original = tasks[index]
        var updated = original
        updated.addRelation(relation, kind: kind)
        tasks[index] = updated
        let result = await mutator.persistAddRelation(
            relation, kind: kind, updated: updated, original: original, relationRepository: relationRepository,
        )
        acceptMutationResult(result, replacing: updated)
    }

    /// Deletes a task from the server and drops it from the local list on
    /// success. Vikunja soft-deletes tasks server-side rather than cascading
    /// the delete to subtasks/relations, so nothing else in the tree needs
    /// updating here.
    public func delete(_ task: VikunjaTask) async {
        loadVersion += 1
        if await mutator.delete(task) {
            tasks.removeAll { $0.id == task.id }
        }
    }

    public func setSelectedCompletion(isDone: Bool, visibleTasks: [VikunjaTask]) async {
        guard !completionState.hasPendingChanges else { return }
        await bulkSelection.setCompletion(visibleTasks: visibleTasks, isDone: isDone) { selected in
            loadVersion += 1
            let updated = try await bulkUpdateRepository.setCompletion(taskIDs: selected.map(\.id), isDone: isDone)
            loadVersion += 1
            for task in updated {
                guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { continue }
                // Local observations may refresh other fields while the write is pending.
                tasks[index].isDone = task.isDone
            }
            if isDone {
                hapticPresenter.play(.success)
            }
        }
    }

    /// Moves every overdue task the list shows to the end of today or
    /// tomorrow in one bulk write. Waits for pending individual completion
    /// writes, like bulk completion, and is unavailable while selecting.
    public func rescheduleOverdue(_ overdueTasks: [VikunjaTask], to shortcut: DueDateShortcut) async {
        guard !completionState.hasPendingChanges, !bulkSelection.isSelecting else { return }
        await overdueRescheduler.reschedule(overdueTasks, to: shortcut) { ids, dueDate in
            loadVersion += 1
            let updated = try await bulkUpdateRepository.setDueDate(taskIDs: ids, dueDate: dueDate)
            loadVersion += 1
            for task in updated {
                guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { continue }
                // Local observations may refresh other fields while the write is pending.
                tasks[index].dueDate = task.dueDate
            }
        }
    }

    /// Accepted local deletions disappear immediately; rejected items remain selected.
    public func deleteSelectedTasks(visibleTasks: [VikunjaTask]) async {
        loadVersion += 1
        await bulkSelection.delete(visibleTasks: visibleTasks) { task in
            guard await mutator.delete(task, showsFeedback: false) else { return false }
            loadVersion += 1
            tasks.removeAll { $0.id == task.id }
            return true
        }
    }

    /// Loads every project on the instance, for the "Move to Project"
    /// picker. Failures leave `allProjects` at whatever it already was.
    public func loadMoveCandidates() async {
        allProjects = await (try? projectRepository.fetchProjects())?.realProjectsOnly() ?? allProjects
    }

    /// Moves `task` to `destination` and drops it from the local list on
    /// success — it no longer belongs to the Today view after the move.
    public func move(_ task: VikunjaTask, to destination: Project) async {
        loadVersion += 1
        if await mutator.move(task, to: destination) {
            tasks.removeAll { $0.id == task.id }
        }
    }

    /// Builds a `DuplicateTaskViewModel` for `task`, resolving its project
    /// from `projectsByID` — falls back to a bare `Project` seeded from
    /// `task.projectID` on the off chance the lookup misses (`load()` always
    /// populates both from the same fetch, so this is only a defensive
    /// fallback), mirroring `TaskDetailViewModel.makeDuplicateTaskViewModel()`.
    public func makeDuplicateTaskViewModel(for task: VikunjaTask) -> DuplicateTaskViewModel {
        let sourceProject = projectsByID[task.projectID] ?? Project(
            id: task.projectID, title: "",
        )
        return DuplicateTaskViewModel(
            source: task,
            sourceProject: sourceProject,
            taskRepository: taskRepository,
            labelRepository: labelRepository,
            relationRepository: relationRepository,
            projectRepository: projectRepository,
            toastPresenter: toastPresenter,
            hapticPresenter: hapticPresenter,
            toastOpensTask: true,
        )
    }

    /// Observation can reorder or remove a row while a write is suspended.
    /// Apply the result only if that same optimistic value is still visible.
    private func acceptMutationResult(_ result: VikunjaTask, replacing expected: VikunjaTask) {
        guard let index = tasks.firstIndex(where: { $0.id == expected.id }), tasks[index] == expected else { return }
        tasks[index] = result
    }

    public func start() async {
        await synchronization.start(reload: { await self.load() }, onInitialFailure: { message in
            if !tasks.isEmpty {
                toastPresenter.show(message, style: .error)
            } else {
                loadState = .failure(message)
            }
        })
    }

    public func observeLocalChanges() async {
        await synchronization.observe {
            if self.hasRequestedLabels {
                await self.loadAllLabels()
            }
            await self.load()
        }
    }

    public func refresh() async {
        await synchronization.refresh(reload: { await self.load() })
    }
}

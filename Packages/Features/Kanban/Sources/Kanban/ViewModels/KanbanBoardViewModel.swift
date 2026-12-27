import Foundation
import Observation
import VikunjaCore
import VikuUI

/// Reads repository snapshots; explicit refresh owns downloads for the selected board source.
@MainActor
@Observable
public final class KanbanBoardViewModel {
    public let project: Project
    /// Columns in display order: the server's manual order, or sorted by `cardOrder`.
    public private(set) var buckets: [KanbanBucket] = []
    /// Local display preference for the current board. Never written to the server.
    public private(set) var cardOrder: KanbanCardOrder = .manual
    public private(set) var loadState: ScreenLoadState<Void> = .idle
    public private(set) var hasSnapshot = false
    public private(set) var supportsWrites = false
    public private(set) var supportsTaskCreation = false
    public private(set) var requiresConnection = false
    public private(set) var isRefreshing = false
    public private(set) var isReordering = false
    public private(set) var boardCatalog: [KanbanViewSummary]?
    public private(set) var viewID: Int?
    public var isLoading: Bool {
        loadState == .loading
    }

    public private(set) var needsProjectSync = false

    private(set) var preferredViewID: Int?
    private var selectionVersion = 0
    private let repository: KanbanBoardRepositoryProtocol
    private let orderingRepository: KanbanTaskOrderingProtocol?
    private let cardOrderStore: KanbanCardOrderStoring?
    /// The latest snapshot in server order, kept so changing `cardOrder` never needs a reload.
    private var serverBuckets: [KanbanBucket] = []
    private let trigger: SyncTriggering
    private let synchronization: LocalScreenSync
    private let toastPresenter: ToastPresenting
    private let hapticPresenter: HapticFeedbackPresenting
    // Local cache reads must not settle an in-flight download.
    private var missingSnapshotState: ScreenLoadState<Void>?
    private var loadVersion = 0
    private var isObserving = false
    private var pendingActions: Set<EntityID> = []

    public init(
        project: Project, repository: KanbanBoardRepositoryProtocol,
        orderingRepository: KanbanTaskOrderingProtocol? = nil,
        cardOrderStore: KanbanCardOrderStoring? = nil,
        syncTrigger: SyncTriggering, localData: LocalDataObserving,
        toastPresenter: ToastPresenting,
        hapticPresenter: HapticFeedbackPresenting = NoopHapticFeedback(),
    ) {
        self.project = project
        self.repository = repository
        self.orderingRepository = orderingRepository
        self.cardOrderStore = cardOrderStore
        self.trigger = syncTrigger
        self.synchronization = LocalScreenSync(
            trigger: syncTrigger, localData: localData, toastPresenter: toastPresenter,
        )
        self.toastPresenter = toastPresenter
        self.hapticPresenter = hapticPresenter
    }

    public func start(preferredViewID: Int? = nil) async {
        if self.preferredViewID != preferredViewID {
            self.preferredViewID = preferredViewID
            selectionVersion += 1
            loadVersion += 1
            isRefreshing = false
            missingSnapshotState = nil
            setViewID(nil)
            clearSnapshot()
            loadState = .loading
        }
        let selection = selectionVersion
        await load()
        guard selection == selectionVersion, !Task.isCancelled, !needsProjectSync else { return }
        await refresh()
    }

    public func observeLocalChanges() async {
        guard !isObserving else { return }
        isObserving = true
        defer { isObserving = false }
        await synchronization.observe { await self.load() }
    }

    public func load() async {
        loadVersion += 1
        let version = loadVersion
        if !hasSnapshot, missingSnapshotState == nil {
            loadState = .loading
        }
        do {
            let catalog = try await repository.fetchBoardCatalog(projectID: project.id)
            guard version == loadVersion, !Task.isCancelled else { return }
            let requested = if let views = catalog {
                views.first { $0.id == preferredViewID }?.id ?? views.first?.id
            } else {
                preferredViewID ?? viewID
            }
            let snapshot = try await repository.fetchBoard(projectID: project.id, viewID: requested)
            guard version == loadVersion, !Task.isCancelled else { return }
            boardCatalog = catalog
            switch snapshot {
            case .waitingForProject, .unavailable:
                needsProjectSync = snapshot == .waitingForProject
                setViewID(requested)
                clearSnapshot()
                if needsProjectSync || catalog?.isEmpty == true {
                    loadState = .loaded
                } else {
                    loadState = isRefreshing ? .loading : (missingSnapshotState ?? .loading)
                }
            case let .available(board):
                needsProjectSync = false
                setViewID(board.viewID)
                serverBuckets = board.buckets
                arrangeBuckets()
                hasSnapshot = true
                supportsWrites = board.supportsWrites
                supportsTaskCreation = board.supportsTaskCreation
                requiresConnection = board.requiresConnection
                loadState = .loaded
            }
        } catch {
            guard version == loadVersion, !Task.isCancelled else { return }
            if hasSnapshot {
                show(error)
            } else {
                let failure: ScreenLoadState<Void> = .failure(message(error))
                missingSnapshotState = failure
                loadState = failure
            }
        }
    }

    public func refresh() async {
        guard !isRefreshing, !needsProjectSync else { return }
        let selection = selectionVersion
        isRefreshing = true
        if !hasSnapshot {
            loadState = .loading
        }
        defer { finishRefresh(selection: selection) }
        do {
            do {
                try await trigger.refresh(scope: .kanban(projectID: project.id, viewID: preferredViewID))
            } catch let conflicts as SyncConflictsPending {
                guard selection == selectionVersion, !Task.isCancelled else { return }
                toastPresenter.show(conflicts.localizedDescription, style: .info)
            }
            guard selection == selectionVersion, !Task.isCancelled else { return }
            // An online response without a board is not an offline-cache miss.
            missingSnapshotState = .failure(message(VikunjaError.notFound))
            await load()
        } catch is CancellationError {
        } catch {
            await handleRefreshFailure(error, selection: selection)
        }
    }

    private func handleRefreshFailure(_ error: any Error, selection: Int) async {
        guard selection == selectionVersion, !Task.isCancelled else { return }
        await load()
        guard selection == selectionVersion, !Task.isCancelled else { return }
        if hasSnapshot {
            show(error)
        } else if boardCatalog?.isEmpty != true {
            missingSnapshotState = (error as? VikunjaError) == .offline
                ? .loaded : .failure(message(error))
            loadState = missingSnapshotState ?? .idle
        }
    }

    private func finishRefresh(selection: Int) {
        guard selection == selectionVersion else { return }
        isRefreshing = false
        if !hasSnapshot, !needsProjectSync, loadState == .loading {
            let settledState = missingSnapshotState ?? .idle
            missingSnapshotState = settledState
            loadState = settledState
        }
    }

    private func clearSnapshot() {
        hasSnapshot = false
        supportsWrites = false
        supportsTaskCreation = false
        requiresConnection = false
        serverBuckets = []
        buckets = []
    }

    /// Each board keeps its own order, so switching boards restores that board's choice.
    private func setViewID(_ id: Int?) {
        guard id != viewID else { return }
        viewID = id
        cardOrder = id.flatMap { cardOrderStore?.cardOrder(forViewID: $0) } ?? .manual
    }

    /// Changes only how this device draws the current board; no task position is written.
    public func setCardOrder(_ order: KanbanCardOrder) {
        guard let viewID, order != cardOrder else { return }
        cardOrder = order
        cardOrderStore?.setCardOrder(order, forViewID: viewID)
        arrangeBuckets()
    }

    private func arrangeBuckets() {
        buckets = serverBuckets.map { bucket in
            var arranged = bucket
            arranged.tasks = cardOrder.arranged(bucket.tasks)
            return arranged
        }
    }

    public func moveTask(_ task: VikunjaTask, to bucket: KanbanBucket) async {
        _ = await moveTask(taskID: task.id, to: bucket)
    }

    public func moveOptions(for task: VikunjaTask) -> KanbanTaskMoveOptions? {
        guard supportsWrites, let viewID, !pendingActions.contains(task.id),
              let source = buckets.first(where: { $0.tasks.contains { $0.id == task.id } })
        else { return nil }

        return KanbanTaskMoveOptions(
            taskID: task.id, viewID: viewID, sourceBucketID: source.id,
            destinations: buckets.map { bucket in
                .init(id: bucket.id, title: bucket.title, isFull: bucket.isFull)
            },
        )
    }

    public func moveTask(_ options: KanbanTaskMoveOptions, to bucketID: Int) async {
        guard options.destinations.contains(where: { $0.id == bucketID && !$0.isFull }) else { return }
        await moveTask(taskID: options.taskID, toBucketID: bucketID, from: options)
    }

    /// Returns whether the visible snapshot no longer contains the source card.
    @discardableResult
    func moveTask(taskID: EntityID, to bucket: KanbanBucket) async -> Bool {
        await moveTask(taskID: taskID, toBucketID: bucket.id)
    }

    @discardableResult
    private func moveTask(taskID: EntityID, toBucketID: Int, from options: KanbanTaskMoveOptions? = nil) async -> Bool {
        guard !Task.isCancelled, supportsWrites, let viewID,
              let source = buckets.first(where: { $0.tasks.contains { $0.id == taskID } }),
              source.id != toBucketID,
              let current = buckets.first(where: { $0.id == toBucketID })
        else { return false }
        if let options, options.viewID != viewID || options.sourceBucketID != source.id {
            return false
        }
        guard !current.isFull else {
            show(VikunjaError.bucketCapacity(column: current.title, project: project.title))
            return false
        }
        guard pendingActions.insert(taskID).inserted else { return false }
        defer { pendingActions.remove(taskID) }
        let previousDone = source.tasks.first { $0.id == taskID }?.isDone
        do {
            let moved = try await repository.moveTask(
                taskID: taskID,
                projectID: project.id,
                viewID: viewID,
                bucketID: toBucketID,
            )
            if previousDone == false, moved.isDone {
                hapticPresenter.play(.success)
            }
            await load()
            return buckets.first(where: { $0.id == source.id })?.tasks.contains { $0.id == taskID } != true
        } catch is CancellationError {
            return false
        } catch {
            show(error)
            return false
        }
    }

    /// Uses the complete bucket, including cards hidden by the board's search.
    /// A sorted board offers no ordering: the sort would immediately undo the move.
    public func orderingOptions(for task: VikunjaTask) -> KanbanTaskOrderingOptions? {
        guard supportsWrites, orderingRepository != nil, !isReordering, cardOrder == .manual, let viewID,
              !pendingActions.contains(task.id),
              let bucket = serverBuckets.first(where: { $0.tasks.contains { $0.id == task.id } }) else { return nil }
        var placements: [KanbanTaskPlacement] = []
        if bucket.tasks.first?.id != task.id {
            placements.append(.top)
        }
        if bucket.tasks.last?.id != task.id {
            placements.append(.bottom)
        }
        return KanbanTaskOrderingOptions(taskID: task.id, viewID: viewID, bucketID: bucket.id, placements: placements)
    }

    /// True when ordering would be offered for `task` if the board used its manual order,
    /// so menus can show the actions disabled and explain why.
    public func isOrderingBlockedBySort(for task: VikunjaTask) -> Bool {
        cardOrder != .manual && supportsWrites && orderingRepository != nil && viewID != nil
            && serverBuckets.contains { bucket in bucket.tasks.count > 1 && bucket.tasks.contains { $0.id == task.id } }
    }

    public func reorderTask(_ options: KanbanTaskOrderingOptions, to placement: KanbanTaskPlacement) async {
        guard !Task.isCancelled, supportsWrites, !isReordering, cardOrder == .manual, let orderingRepository,
              viewID == options.viewID, options.placements.contains(placement),
              let bucket = serverBuckets.first(where: { $0.tasks.contains { $0.id == options.taskID } }),
              bucket.id == options.bucketID, pendingActions.insert(options.taskID).inserted else { return }
        isReordering = true
        defer {
            isReordering = false
            pendingActions.remove(options.taskID)
        }
        do {
            try await orderingRepository.reorderTask(
                taskID: options.taskID, projectID: project.id, viewID: options.viewID,
                bucketID: options.bucketID, placement: placement,
            )
            await load()
        } catch is CancellationError {
        } catch {
            show(error)
        }
    }

    public func toggleDone(_ task: VikunjaTask) async {
        guard let current = buckets.flatMap(\.tasks).first(where: { $0.id == task.id }) else { return }
        await setCompletion(current, isDone: !current.isDone)
    }

    /// Menus carry an explicit target state. If sync already applied that state
    /// while the menu was open, its command must not accidentally toggle it back.
    public func setCompletion(_ task: VikunjaTask, isDone: Bool) async {
        guard supportsWrites, let viewID, let current = self.task(id: task.id), current.isDone != isDone,
              pendingActions.insert(task.id).inserted else { return }
        defer { pendingActions.remove(task.id) }
        do {
            let updated = try await repository.setCompletion(
                taskID: task.id, projectID: project.id, viewID: viewID, isDone: isDone,
            )
            if !current.isDone, updated.isDone {
                hapticPresenter.play(.success)
            }
            await load()
        } catch is CancellationError {
        } catch {
            if let error = error as? VikunjaError {
                toastPresenter.show(error.completionFailureMessage(isDone: isDone), style: .error)
            } else {
                show(error)
            }
        }
    }

    /// Resolves live card fields for sheets that remain open during local updates.
    public func task(id: EntityID) -> VikunjaTask? {
        buckets.lazy.flatMap(\.tasks).first { $0.id == id }
    }

    /// Success means the repository accepted the task, including an offline local creation.
    @discardableResult
    public func createTask(title: String, in bucket: KanbanBucket) async -> Bool {
        guard supportsWrites, supportsTaskCreation, let viewID,
              let current = buckets.first(where: { $0.id == bucket.id }) else { return false }
        guard !current.isFull else {
            show(VikunjaError.bucketCapacity(column: current.title, project: project.title))
            return false
        }
        do {
            _ = try await repository.createTask(
                title: title, projectID: project.id, viewID: viewID, bucketID: bucket.id,
            )
            await load()
            return true
        } catch is CancellationError {
            return false
        } catch {
            show(error)
            return false
        }
    }

    private func message(_ error: any Error) -> String {
        (error as? VikunjaError)?.displayMessage ?? error.localizedDescription
    }

    private func show(_ error: any Error) {
        toastPresenter.show(message(error), style: (error as? VikunjaError) == .offline ? .info : .error)
    }
}

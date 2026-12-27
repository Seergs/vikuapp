import Foundation
@testable import Kanban
import VikunjaCore

@MainActor
final class FakeBucketRepository: KanbanBoardRepositoryProtocol, KanbanTaskOrderingProtocol {
    func hasCachedKanbanSupport() async throws -> Bool {
        hasSnapshot
    }

    var buckets: [KanbanBucket] = []
    var catalog: [KanbanViewSummary]?
    var boardSnapshots: [Int: [KanbanBucket]] = [:]
    var fetchError: VikunjaError?
    var moveError: (any Error)?
    var afterMove: (@MainActor () -> Void)?
    var createError: (any Error)?
    var reorderError: (any Error)?
    var beforeReorder: (@MainActor () async throws -> Void)?
    var defaultBucketID: Int?
    var viewID = 7
    var hasSnapshot = true
    var waitingForProject = false
    var supportsWrites = true
    var supportsTaskCreation = true
    var requiresConnection = false
    private(set) var movedTaskIDs: [(taskID: EntityID, bucketID: Int)] = []
    private(set) var createdTasks: [(task: VikunjaTask, bucketID: Int)] = []
    struct RecordedOrder {
        let taskID: EntityID
        let projectID: EntityID
        let viewID: Int
        let bucketID: Int
        let placement: KanbanTaskPlacement
    }

    private(set) var reorderedTasks: [RecordedOrder] = []

    func fetchBoardCatalog(projectID: EntityID) async throws -> [KanbanViewSummary]? {
        catalog
    }

    func reorderTask(
        taskID: EntityID, projectID: EntityID, viewID: Int, bucketID: Int, placement: KanbanTaskPlacement,
    ) async throws {
        reorderedTasks.append(RecordedOrder(
            taskID: taskID, projectID: projectID, viewID: viewID, bucketID: bucketID, placement: placement,
        ))
        try await beforeReorder?()
        if let reorderError {
            throw reorderError
        }
        guard let bucket = buckets.firstIndex(where: { $0.id == bucketID }),
              let index = buckets[bucket].tasks.firstIndex(where: { $0.id == taskID }) else {
            throw VikunjaError.notFound
        }
        let task = buckets[bucket].tasks.remove(at: index)
        buckets[bucket].tasks.insert(task, at: placement == .top ? 0 : buckets[bucket].tasks.count)
    }

    func fetchBoard(projectID: EntityID, viewID: Int?) async throws -> KanbanBoardSnapshot {
        if let fetchError {
            throw fetchError
        }
        if waitingForProject {
            return .waitingForProject
        }
        if let viewID, catalog != nil {
            guard let buckets = boardSnapshots[viewID] else { return .unavailable }
            return .available(KanbanBoard(
                viewID: viewID, buckets: buckets, defaultBucketID: buckets.first?.id,
                supportsWrites: supportsWrites, lastPulledAt: Date(timeIntervalSince1970: 1_700_000_000),
            ))
        }
        guard hasSnapshot else { return .unavailable }
        return .available(KanbanBoard(
            viewID: self.viewID,
            buckets: buckets,
            defaultBucketID: defaultBucketID ?? buckets.first?.id,
            supportsWrites: supportsWrites,
            lastPulledAt: Date(timeIntervalSince1970: 1_700_000_000),
            supportsTaskCreation: supportsTaskCreation, requiresConnection: requiresConnection,
        ))
    }

    func moveTask(taskID: EntityID, projectID: EntityID, viewID: Int, bucketID: Int) async throws -> VikunjaTask {
        if let moveError {
            throw moveError
        }
        movedTaskIDs.append((taskID, bucketID))
        guard let source = buckets.firstIndex(where: { $0.tasks.contains { $0.id == taskID } }),
              let destination = buckets.firstIndex(where: { $0.id == bucketID }),
              var task = buckets[source].tasks.first(where: { $0.id == taskID }) else { throw VikunjaError.notFound }
        buckets[source].tasks.removeAll { $0.id == taskID }
        if buckets[destination].isDoneBucket {
            task.isDone = true
        } else if buckets[source].isDoneBucket {
            task.isDone = false
        }
        buckets[destination].tasks.append(task)
        afterMove?()
        return task
    }

    func setCompletion(
        taskID: EntityID, projectID: EntityID, viewID: Int, isDone: Bool,
    ) async throws -> VikunjaTask {
        if let moveError {
            throw moveError
        }
        guard let source = buckets.firstIndex(where: { $0.tasks.contains { $0.id == taskID } }),
              let index = buckets[source].tasks.firstIndex(where: { $0.id == taskID }) else {
            throw VikunjaError.notFound
        }
        let target = KanbanCompletion.destination(
            isDone: isDone, currentBucketID: buckets[source].id,
            doneBucketID: buckets.first(where: \.isDoneBucket)?.id,
            defaultBucketID: defaultBucketID, firstBucketID: buckets.first?.id,
        )
        if let target, target != buckets[source].id {
            guard buckets.first(where: { $0.id == target })?.isFull == false else {
                throw VikunjaError.bucketCapacity(
                    column: buckets.first(where: { $0.id == target })?.title ?? "", project: "Work",
                )
            }
            return try await moveTask(taskID: taskID, projectID: projectID, viewID: viewID, bucketID: target)
        }
        buckets[source].tasks[index].isDone = isDone
        return buckets[source].tasks[index]
    }

    func createTask(title: String, projectID: EntityID, viewID: Int, bucketID: Int) async throws -> VikunjaTask {
        if let createError {
            throw createError
        }
        guard let destination = buckets.firstIndex(where: { $0.id == bucketID }) else { throw VikunjaError.notFound }
        let task = VikunjaTask(
            id: .local(UUID()),
            title: title,
            isDone: buckets[destination].isDoneBucket,
            projectID: projectID,
        )
        createdTasks.append((task, bucketID))
        buckets[destination].tasks.append(task)
        return task
    }
}

@MainActor
final class TestScreenSync: SyncTriggering, LocalDataObserving {
    var refreshError: VikunjaError?
    var onRefresh: (() async throws -> Void)?
    private(set) var scopes: [SyncScope] = []
    private(set) var subscriptions = 0
    private(set) var terminations = 0
    private var continuation: AsyncThrowingStream<Void, Error>.Continuation?
    func hasInitialSnapshot() async throws -> Bool {
        true
    }

    func prepare() async throws {}
    func refresh(scope: SyncScope) async throws {
        scopes.append(scope)
        try await onRefresh?()
        if let refreshError {
            throw refreshError
        }
    }

    func localChanges() async -> AsyncThrowingStream<Void, Error> {
        subscriptions += 1
        return AsyncThrowingStream { continuation in
            self.continuation = continuation
            continuation.yield(())
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in self?.terminations += 1 }
            }
        }
    }

    func invalidate() {
        continuation?.yield(())
    }
}

final class FakeToastPresenter: ToastPresenting, @unchecked Sendable {
    private(set) var shownMessages: [(message: String, style: ToastStyle)] = []

    func show(_ message: String, style: ToastStyle) {
        shownMessages.append((message, style))
    }
}

final class FakeHapticPresenter: HapticFeedbackPresenting, @unchecked Sendable {
    private(set) var played: [HapticStyle] = []

    func play(_ style: HapticStyle) {
        played.append(style)
    }
}

@MainActor
final class FakeCardOrderStore: KanbanCardOrderStoring {
    var orders: [Int: KanbanCardOrder] = [:]

    func cardOrder(forViewID viewID: Int) -> KanbanCardOrder {
        orders[viewID] ?? .manual
    }

    func setCardOrder(_ order: KanbanCardOrder, forViewID viewID: Int) {
        orders[viewID] = order
    }
}

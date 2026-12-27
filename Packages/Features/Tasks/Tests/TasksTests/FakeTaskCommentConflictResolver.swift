import Foundation
import VikunjaCore

final class FakeTaskCommentConflictResolver: TaskCommentConflictResolving, @unchecked Sendable {
    var cached: TaskCommentConflict?
    var refreshed: Result<TaskCommentConflict?, Error> = .success(nil)
    var resolveResult: Result<TaskCommentConflict?, Error> = .success(nil)
    private(set) var resolved: [(seen: TaskCommentConflict, side: TaskConflictSide)] = []
    /// What `observeConflicts` emits; finish it to end the observation.
    let observed = AsyncThrowingStream<[TaskCommentConflictReference], Error>.makeStream()

    func conflict(operationID _: Int64) async throws -> TaskCommentConflict? {
        cached
    }

    func observeConflicts(
        taskID _: EntityID,
    ) async -> AsyncThrowingStream<[TaskCommentConflictReference], Error> {
        observed.stream
    }

    func refreshConflict(operationID _: Int64) async throws -> TaskCommentConflict? {
        try refreshed.get()
    }

    func resolveConflict(
        operationID _: Int64, seen: TaskCommentConflict, keeping side: TaskConflictSide,
    ) async throws -> TaskCommentConflict? {
        resolved.append((seen, side))
        return try resolveResult.get()
    }
}

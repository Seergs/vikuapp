import Foundation
import VikunjaCore

final class FakeTaskConflictResolver: TaskConflictResolving, @unchecked Sendable {
    var cached: TaskConflict?
    var refreshed: Result<TaskConflict?, Error> = .success(nil)
    var resolveResult: TaskConflict?
    private(set) var resolved: [(seen: TaskConflict, choices: [TaskConflictField: TaskConflictSide])] = []
    /// What `observeConflict` emits; finish it to end the observation.
    let observed = AsyncThrowingStream<TaskConflictReference?, Error>.makeStream()

    func conflict(operationID _: Int64) async throws -> TaskConflict? {
        cached
    }

    func refreshConflict(operationID _: Int64) async throws -> TaskConflict? {
        try refreshed.get()
    }

    func resolveConflict(
        operationID _: Int64, seen: TaskConflict, choices: [TaskConflictField: TaskConflictSide],
    ) async throws -> TaskConflict? {
        resolved.append((seen, choices))
        return resolveResult
    }

    func observeConflict(taskID _: EntityID) async -> AsyncThrowingStream<TaskConflictReference?, Error> {
        observed.stream
    }
}

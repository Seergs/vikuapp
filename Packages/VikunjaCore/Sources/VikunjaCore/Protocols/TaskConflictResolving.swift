import Foundation

/// Reads and settles one account's conflicted task edits, field by field.
/// Bound to the account at composition, like `KanbanCreationRecovering`.
public protocol TaskConflictResolving: Sendable {
    /// The conflict as last known locally. `nil` once operation `id` is no
    /// longer a conflicted task edit, for example after a sync resolved it.
    func conflict(operationID id: Int64) async throws -> TaskConflict?

    /// Follows whether task `taskID` has a conflicted edit that
    /// `resolveConflict` can settle: emits it now and again whenever it
    /// changes, and `nil` once there is none.
    func observeConflict(taskID: EntityID) async -> AsyncThrowingStream<TaskConflictReference?, Error>

    /// Syncs the account first, so the comparison uses the server's latest
    /// version, then returns the conflict like `conflict(operationID:)`.
    /// Throws `VikunjaError.offline` without connectivity and
    /// `TaskConflictTargetUnavailable` if the edit moved to local recovery.
    func refreshConflict(operationID id: Int64) async throws -> TaskConflict?

    /// Applies one choice per field and lets the normal sync send or drop the
    /// edit. `seen` is the conflict the person decided on: when the stored
    /// conflict no longer matches it, nothing changes and the current one is
    /// returned so it can be reviewed again. Returns `nil` once applied, or
    /// when the conflict is already gone. Throws `TaskConflictTargetUnavailable`
    /// if the edit moved to local recovery.
    func resolveConflict(
        operationID id: Int64, seen: TaskConflict, choices: [TaskConflictField: TaskConflictSide],
    ) async throws -> TaskConflict?
}

/// The task disappeared while its pending changes were being reviewed.
public struct TaskConflictTargetUnavailable: Error, Sendable {
    public init() {}
}

/// A resolvable task conflict and the queued operation that holds it.
public struct TaskConflictReference: Hashable, Sendable {
    public let operationID: Int64
    public let conflict: TaskConflict

    public init(operationID: Int64, conflict: TaskConflict) {
        self.operationID = operationID
        self.conflict = conflict
    }
}

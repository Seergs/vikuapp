import Foundation

/// Reads and settles one account's conflicted comment edits.
/// Bound to the account at composition, like `TaskConflictResolving`.
public protocol TaskCommentConflictResolving: Sendable {
    /// The conflict as last known locally. `nil` once operation `id` is no
    /// longer a conflicted comment edit.
    func conflict(operationID id: Int64) async throws -> TaskCommentConflict?

    /// Follows the conflicted comment edits of task `taskID`: emits them now
    /// and again whenever they change.
    func observeConflicts(taskID: EntityID) async -> AsyncThrowingStream<[TaskCommentConflictReference], Error>

    /// Downloads the comment's thread first, so the comparison uses the
    /// server's latest version, then returns the conflict like
    /// `conflict(operationID:)`. Throws `VikunjaError.offline` without
    /// connectivity and `TaskConflictTargetUnavailable` if the edit moved to
    /// local recovery because its task is gone.
    func refreshConflict(operationID id: Int64) async throws -> TaskCommentConflict?

    /// Keeps one version. `.server` drops the local text, and also the local
    /// copy of a comment the server deleted. `.local` sends the local text,
    /// which a deleted comment can't accept, so that conflict stays open.
    /// `seen` is the conflict the person decided on: when the stored conflict
    /// no longer matches it, nothing changes and the current one is returned.
    /// Returns `nil` once applied, or when the conflict is already gone.
    func resolveConflict(
        operationID id: Int64, seen: TaskCommentConflict, keeping side: TaskConflictSide,
    ) async throws -> TaskCommentConflict?
}

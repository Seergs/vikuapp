import Foundation

/// Reads and settles one account's conflicted task edits, field by field.
/// Bound to the account at composition, like `KanbanCreationRecovering`.
public protocol TaskConflictResolving: Sendable {
    /// The conflict as last known locally. `nil` once operation `id` is no
    /// longer a conflicted task edit, for example after a sync resolved it.
    func conflict(operationID id: Int64) async throws -> TaskConflict?

    /// Syncs the account first, so the comparison uses the server's latest
    /// version, then returns the conflict like `conflict(operationID:)`.
    /// Throws `VikunjaError.offline` without connectivity.
    func refreshConflict(operationID id: Int64) async throws -> TaskConflict?

    /// Applies one choice per field and lets the normal sync send or drop the
    /// edit. `seen` is the conflict the person decided on: when the stored
    /// conflict no longer matches it, nothing changes and the current one is
    /// returned so it can be reviewed again. Returns `nil` once applied, or
    /// when the conflict is already gone.
    func resolveConflict(
        operationID id: Int64, seen: TaskConflict, choices: [TaskConflictField: TaskConflictSide],
    ) async throws -> TaskConflict?
}

/// Deletes tasks and projects in a way that can be undone, and restores them.
/// Works offline: a restore is queued like any other change, and undoing a
/// deletion that never reached the server simply drops it.
public protocol TrashManaging: Sendable {
    /// Returns what to restore to undo the deletion, or `nil` when the task
    /// was never uploaded and is gone for good.
    func deleteTask(id: EntityID) async throws -> TrashItem?

    /// Returns what to restore to undo the deletion, or `nil` when the project
    /// was never uploaded and is gone for good.
    func deleteProject(id: EntityID) async throws -> TrashItem?

    func restore(_ item: TrashItem) async throws
}

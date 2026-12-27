import VikunjaCore

public extension TaskDetailViewModel {
    /// Follows whether this task has a conflict to review, so the banner
    /// appears and disappears as the queue changes, including after a sync
    /// or the resolution sheet settles it. Ends when the screen goes away.
    func observeConflict() async {
        guard let conflictResolver else { return }
        do {
            for try await reference in await conflictResolver.observeConflict(taskID: task.id) {
                if let reference, !reference.conflict.conflictingFields.isEmpty {
                    conflict = reference
                } else {
                    conflict = nil
                }
            }
        } catch {
            // The banner is a hint; Pending Sync still lists the conflict.
            conflict = nil
        }
    }

    /// Follows this task's conflicted comment edits until the calling task
    /// is cancelled.
    func observeCommentConflicts() async {
        guard let commentConflictResolver else { return }
        do {
            for try await references in await commentConflictResolver.observeConflicts(taskID: task.id) {
                commentConflicts = Dictionary(
                    references.map { ($0.conflict.commentID, $0) }, uniquingKeysWith: { first, _ in first },
                )
            }
        } catch {
            // The notice is a hint; Pending Sync still lists the conflict.
            commentConflicts = [:]
        }
    }
}

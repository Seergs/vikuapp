import VikunjaCore

/// What Quick Add needs to create the other side of a relation from a task
/// picker opened outside the task's own detail screen.
public struct RelatedTaskDraft: Hashable, Sendable {
    /// The task whose menu opened the picker. The new task is linked to it.
    public let task: VikunjaTask
    /// The task's real project, never the saved filter it was reached from.
    /// `nil` when its metadata isn't available; `task.projectID` still applies.
    public let project: Project?
    public let kind: RelationKind
    /// The picker's search text, used as the initial title.
    public let title: String

    public init(task: VikunjaTask, project: Project?, kind: RelationKind, title: String) {
        self.task = task
        self.project = project
        self.kind = kind
        self.title = title
    }
}

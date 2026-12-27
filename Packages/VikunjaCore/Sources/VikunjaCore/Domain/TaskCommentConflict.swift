import Foundation

/// A queued comment edit that can't be sent as it is: the comment's text also
/// changed on the server, or the comment was deleted there.
public struct TaskCommentConflict: Hashable, Sendable {
    /// What the server holds for the comment.
    public enum ServerVersion: Hashable, Sendable {
        case text(String)
        case deleted
    }

    public let taskID: EntityID
    public let commentID: EntityID
    /// The text the edit started from; `nil` for edits queued by versions of
    /// the app that didn't record it.
    public let base: String?
    /// The text the person wrote, kept only on this device.
    public let local: String
    public let server: ServerVersion

    public init(
        taskID: EntityID, commentID: EntityID, base: String?, local: String, server: ServerVersion,
    ) {
        self.taskID = taskID
        self.commentID = commentID
        self.base = base
        self.local = local
        self.server = server
    }
}

/// A comment conflict and the queued operation that holds it.
public struct TaskCommentConflictReference: Hashable, Sendable {
    public let operationID: Int64
    public let conflict: TaskCommentConflict

    public init(operationID: Int64, conflict: TaskCommentConflict) {
        self.operationID = operationID
        self.conflict = conflict
    }
}

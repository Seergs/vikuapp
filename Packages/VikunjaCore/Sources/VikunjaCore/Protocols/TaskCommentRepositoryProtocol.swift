import Foundation

public protocol TaskCommentRepositoryProtocol: Sendable {
    func fetchCommentSnapshot(taskID: EntityID) async throws -> TaskCommentSnapshot
    func fetchComments(taskID: EntityID) async throws -> [TaskComment]
    func addComment(_ text: String, toTask taskID: EntityID) async throws -> TaskComment
    func updateComment(_ commentID: EntityID, text: String, onTask taskID: EntityID) async throws -> TaskComment
    /// Same as `updateComment(_:text:onTask:)`, for an edit written on top of
    /// `originalText`. A local repository uses it to notice that the comment
    /// changed on the server while the person was still editing.
    func updateComment(
        _ commentID: EntityID, text: String, replacing originalText: String, onTask taskID: EntityID,
    ) async throws -> TaskComment
    func deleteComment(_ commentID: EntityID, fromTask taskID: EntityID) async throws
}

public extension TaskCommentRepositoryProtocol {
    func updateComment(
        _ commentID: EntityID, text: String, replacing _: String, onTask taskID: EntityID,
    ) async throws -> TaskComment {
        try await updateComment(commentID, text: text, onTask: taskID)
    }

    /// Server-backed repositories complete a download on every successful read.
    /// Local repositories must override this to report persisted coverage.
    func fetchCommentSnapshot(taskID: EntityID) async throws -> TaskCommentSnapshot {
        let comments = try await fetchComments(taskID: taskID)
        return TaskCommentSnapshot(comments: comments, lastSuccessfulDownloadAt: Date())
    }
}

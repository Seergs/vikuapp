import Foundation

/// One consistent local view of a conversation and its download coverage.
/// A nil date means the complete server conversation has never been downloaded,
/// even when locally created or legacy cached comments are present.
public struct TaskCommentSnapshot: Sendable {
    public let comments: [TaskComment]
    public let lastSuccessfulDownloadAt: Date?
    /// A task not yet created on the server has no remote conversation to download.
    public let isLocalOnly: Bool
    /// Server ids of comments created on this device, by the local id they had
    /// before syncing, so a screen can keep following one across that change.
    public let aliases: [EntityID: EntityID]

    public init(
        comments: [TaskComment], lastSuccessfulDownloadAt: Date?, isLocalOnly: Bool = false,
        aliases: [EntityID: EntityID] = [:],
    ) {
        self.comments = comments
        self.lastSuccessfulDownloadAt = lastSuccessfulDownloadAt
        self.isLocalOnly = isLocalOnly
        self.aliases = aliases
    }
}

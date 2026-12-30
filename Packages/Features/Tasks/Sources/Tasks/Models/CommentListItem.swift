import Foundation
import VikunjaCore

/// One row of the comment thread.
struct CommentListItem: Identifiable, Equatable {
    /// Stays the same while the comment is being edited, even if it receives
    /// its server id meanwhile, so the field keeps its text and focus.
    let id: EntityID
    let comment: TaskComment

    /// The thread to show while `edited` is open for editing. A comment that a
    /// sync removed stays listed until its edit ends, so the draft isn't lost.
    static func items(
        for comments: [TaskComment], editing edited: TaskComment?, aliases: [EntityID: EntityID],
    ) -> [CommentListItem] {
        guard let edited else {
            return comments.map { CommentListItem(id: $0.id, comment: $0) }
        }
        let currentID = aliases[edited.id] ?? edited.id
        var items = comments.map { comment in
            let isEdited = comment.id == edited.id || comment.id == currentID
            return CommentListItem(id: isEdited ? edited.id : comment.id, comment: comment)
        }
        if !items.contains(where: { $0.id == edited.id }) {
            let index = items.firstIndex { $0.comment.created > edited.created } ?? items.endIndex
            items.insert(CommentListItem(id: edited.id, comment: edited), at: index)
        }
        return items
    }
}

import Foundation
import Observation
import VikuDesignSystem
import VikunjaCore

/// One in-place edit of a comment. It owns both its target and its draft, so
/// starting another edit never retains a previous comment's state.
@MainActor
@Observable
final class CommentEditSession: Identifiable {
    let id = UUID()
    let comment: TaskComment
    let initialText: String
    var draft: String {
        didSet {
            if draft != oldValue {
                failure = nil
            }
        }
    }

    private(set) var isSaving = false
    /// Why the last save didn't go through, until the draft changes.
    private(set) var failure: String?

    init(comment: TaskComment) {
        self.comment = comment
        let text = RichText.plainText(from: comment.comment)
        self.initialText = text
        self.draft = text
    }

    var hasChanges: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
            != initialText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var canSave: Bool {
        !isSaving && hasChanges && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Returns whether the edit is finished. After a failure the session keeps
    /// its draft so the person can retry or copy it.
    func save(using persist: (TaskComment, String) async -> String?) async -> Bool {
        guard canSave else { return false }
        isSaving = true
        defer { isSaving = false }
        let message = await persist(comment, draft)
        failure = message
        return message == nil
    }
}

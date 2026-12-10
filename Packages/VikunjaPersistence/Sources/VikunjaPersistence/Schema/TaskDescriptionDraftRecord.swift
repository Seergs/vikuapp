import Foundation
import GRDB
import VikunjaCore

struct TaskDescriptionDraftRecord: Codable, Sendable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "taskDescriptionDraft"

    let taskLocalID: UUID
    let accountID: UUID
    let revision: UUID
    let originalHTML: String?
    let html: String?
    let updatedAt: Date

    init(task: TaskRecord, draft: TaskDescriptionDraft) {
        self.taskLocalID = task.localID
        self.accountID = task.accountID
        self.revision = draft.revision
        self.originalHTML = draft.originalHTML
        self.html = draft.html
        self.updatedAt = draft.updatedAt
    }

    var draft: TaskDescriptionDraft {
        TaskDescriptionDraft(originalHTML: originalHTML, html: html, revision: revision, updatedAt: updatedAt)
    }

    static func find(for task: TaskRecord, db: Database) throws -> Self? {
        try filter(Column("taskLocalID") == task.localID)
            .filter(Column("accountID") == task.accountID)
            .fetchOne(db)
    }
}

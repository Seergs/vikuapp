import Foundation
import GRDB

/// Row shape of the `task` table: the local cache of a task's core fields —
/// everything `TaskListMutator`/`TaskDetailViewModel` already optimistically
/// mutate today (title, description, done, due date, priority). Labels,
/// relations, comments, and attachments are Slice 4's concern, not this
/// table's. Mapping to/from the `VikunjaCore.VikunjaTask` domain model
/// belongs to the repository that reads/writes this record, not here.
struct TaskRecord: Codable, Equatable, Sendable {
    var localID: UUID
    var accountID: UUID
    var remoteID: Int?
    var title: String
    var description: String?
    var isDone: Bool
    var dueDate: Date?
    var priority: Int
    /// The owning project's local id — resolved the same way a sub-project's
    /// `parentProjectLocalID` is, so a task created offline under a project
    /// that's also only local-so-far still has somewhere to point until both
    /// sync. Unlike a project's parent, never nil: every task belongs to
    /// exactly one project.
    var projectLocalID: UUID
    /// Vikunja's server `updated` timestamp as of the last successful pull
    /// or push; `nil` until the first one. Compared against on push to
    /// detect a server-side edit the queued mutation wasn't based on —
    /// mirrors `ProjectRecord.serverUpdatedAt`.
    var serverUpdatedAt: Date?
    /// The task's labels as of the last pull (or the last successful
    /// `addLabel`/`removeLabel` drain), as their remote ids — comma-joined
    /// since GRDB has no native array column type; empty string when there
    /// are none. A denormalized read-only cache, not a join table.
    /// Resolving these back to `Label` values is `OfflineTaskRepository`'s
    /// job, by looking them up in the already-synced local `label` table —
    /// a label attach/detach still only in the mutation queue (not yet
    /// drained) is resolved separately from there, not from this column.
    var labelRemoteIDs: String = ""
    /// `VikunjaTask.identifier` as the server last reported it. It carries the
    /// project's prefix, so moving the task locally clears it until the
    /// server assigns the new one.
    var identifier: String?
}

extension TaskRecord: FetchableRecord, PersistableRecord {
    static let databaseTableName = "task"
}

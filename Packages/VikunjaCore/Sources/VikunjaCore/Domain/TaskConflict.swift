import Foundation

/// A queued task edit that conflicts with the server, as three versions of
/// the editable fields: `base` (the server state the edit started from),
/// `local` (the queued edit), and `server` (the latest cached server state).
/// Values are typed data; features build any user-facing wording from them.
public struct TaskConflict: Hashable, Sendable {
    public let taskID: EntityID
    public let base: TaskConflictValues
    public let local: TaskConflictValues
    public let server: TaskConflictValues
    /// How each field differs. Fields equal on every side are `.unchanged`.
    public let changes: [TaskConflictField: TaskConflictFieldChange]

    public init(
        taskID: EntityID,
        base: TaskConflictValues,
        local: TaskConflictValues,
        server: TaskConflictValues,
        changes: [TaskConflictField: TaskConflictFieldChange],
    ) {
        self.taskID = taskID
        self.base = base
        self.local = local
        self.server = server
        self.changes = changes
    }

    public func change(for field: TaskConflictField) -> TaskConflictFieldChange {
        changes[field] ?? .unchanged
    }

    /// Fields both sides changed to different values, in display order.
    public var conflictingFields: [TaskConflictField] {
        TaskConflictField.allCases.filter { change(for: $0) == .conflict }
    }
}

/// A task field a full edit writes and a conflict can compare.
public enum TaskConflictField: String, CaseIterable, Hashable, Sendable {
    case title
    case description
    case isDone
    case dueDate
    case priority
    case project
    case reminders
}

/// How one field differs between the base, the queued edit, and the server.
public enum TaskConflictFieldChange: Hashable, Sendable {
    /// No side changed it.
    case unchanged
    /// The queued edit changed it and the server already holds that value,
    /// because it was sent or the server was changed to the same value.
    case applied
    /// Only the queued edit changed it; it applies without a decision.
    case local
    /// Only the server changed it; the server value is kept.
    case server
    /// Both sides changed it to different values; a person must choose.
    case conflict
}

/// The version a person keeps for a conflicting field.
public enum TaskConflictSide: Hashable, Sendable {
    /// The queued local edit's value, sent to the server.
    case local
    /// The server's value; the local value for that field is dropped.
    case server
}

/// One version of a task's editable fields.
/// A relative reminder is described by `relativeTo` and `relativePeriod`;
/// its `reminder` timestamp is derived by the server and not meaningful here.
public struct TaskConflictValues: Hashable, Sendable {
    public let title: String
    public let description: String
    public let isDone: Bool
    public let dueDate: Date?
    public let priority: VikunjaTask.Priority
    public let project: TaskConflictProject
    public let reminders: [TaskReminder]

    public init(
        title: String,
        description: String,
        isDone: Bool,
        dueDate: Date?,
        priority: VikunjaTask.Priority,
        project: TaskConflictProject,
        reminders: [TaskReminder],
    ) {
        self.title = title
        self.description = description
        self.isDone = isDone
        self.dueDate = dueDate
        self.priority = priority
        self.project = project
        self.reminders = reminders
    }
}

/// The project a version of the task belongs to. `title` is `nil` when the
/// project is no longer cached.
public struct TaskConflictProject: Hashable, Sendable {
    public let id: EntityID
    public let title: String?

    public init(id: EntityID, title: String?) {
        self.id = id
        self.title = title
    }
}

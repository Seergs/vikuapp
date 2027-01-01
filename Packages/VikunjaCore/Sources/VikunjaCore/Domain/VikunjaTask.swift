import Foundation

public struct VikunjaTask: Identifiable, Equatable, Hashable, Sendable {
    public let id: EntityID
    public var title: String
    public var description: String?
    public var isDone: Bool
    public var dueDate: Date?
    public var priority: Priority
    public var projectID: EntityID
    public var labels: [Label]
    /// Other tasks related to this one, keyed by relation direction rather
    /// than Vikunja's raw relation-kind strings ("subtask", "blocked",
    /// "blocking", ...) — this is the subset the app surfaces today; more
    /// kinds (e.g. "related", "duplicates") can be added the same way once a
    /// screen needs them.
    public var subtasks: [TaskRelation]
    /// Tasks this one is blocked by (Vikunja's "blocked" relation kind).
    public var dependsOn: [TaskRelation]
    /// Tasks waiting on this one (Vikunja's "blocking" relation kind).
    public var blocks: [TaskRelation]
    /// Every other relation kind Vikunja reports (e.g. "related", "precedes",
    /// "follows", "duplicateof") — kinds that don't need distinct UI
    /// treatment, so they're kept generic here rather than as one named
    /// property each.
    public var otherRelations: [RelationKind: [TaskRelation]]
    public var reminders: [TaskReminder]
    /// The server's own last-modified timestamp. `nil` for a task that
    /// hasn't round-tripped through the network yet (a freshly offline-
    /// created one). Not for display — it's sync bookkeeping, read by
    /// whatever persists this task locally (mirrors `Project.updated`).
    public var updated: Date?
    /// Attachment metadata as the server reported it alongside the task.
    /// `nil` means the source did not report attachments (a local or
    /// offline-created task, or an endpoint not known to include them), never
    /// "no attachments". Attachments are still mutated through
    /// `TaskAttachmentRepositoryProtocol`; this only lets a sync cache them.
    public var attachments: [TaskAttachment]?
    /// The short name people use for the task, such as "VIKU-367", or "#12"
    /// in a project without a prefix. Assigned by the server, so `nil` until
    /// it reports one.
    public var identifier: String?

    public init(
        id: EntityID,
        title: String,
        description: String? = nil,
        isDone: Bool = false,
        dueDate: Date? = nil,
        priority: Priority = .unset,
        projectID: EntityID,
        labels: [Label] = [],
        subtasks: [TaskRelation] = [],
        dependsOn: [TaskRelation] = [],
        blocks: [TaskRelation] = [],
        otherRelations: [RelationKind: [TaskRelation]] = [:],
        reminders: [TaskReminder] = [],
        updated: Date? = nil,
        attachments: [TaskAttachment]? = nil,
        identifier: String? = nil,
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.isDone = isDone
        self.dueDate = dueDate
        self.priority = priority
        self.projectID = projectID
        self.labels = labels
        self.subtasks = subtasks
        self.dependsOn = dependsOn
        self.blocks = blocks
        self.otherRelations = otherRelations
        self.reminders = reminders
        self.updated = updated
        self.attachments = attachments
        self.identifier = identifier
    }

    /// Whether this task is still waiting on an incomplete `dependsOn` task.
    public var isBlocked: Bool {
        !pendingDependencies.isEmpty
    }

    /// The `dependsOn` tasks that still have to be done before this one.
    public var pendingDependencies: [TaskRelation] {
        dependsOn.filter { !$0.isDone }
    }

    /// Whether this task has any relation shown in `TaskDetailView`'s
    /// "Relations" section — `dependsOn`, `blocks`, or any `otherRelations`
    /// kind. Deliberately excludes `subtasks`, which get their own checklist
    /// section instead.
    public var hasRelations: Bool {
        !dependsOn.isEmpty || !blocks.isEmpty || !otherRelations.isEmpty
    }

    /// Adds `relation` to whichever relation collection `kind` maps to: the
    /// named `subtasks`/`dependsOn`/`blocks` arrays for those three kinds,
    /// `otherRelations` for everything else. Shared by every screen that
    /// inserts a relation optimistically, so the routing stays identical to
    /// `TaskDetailViewModel`'s.
    public mutating func addRelation(_ relation: TaskRelation, kind: RelationKind) {
        switch kind {
        case .subtask: subtasks.append(relation)
        case .blocked: dependsOn.append(relation)
        case .blocking: blocks.append(relation)
        default: otherRelations[kind, default: []].append(relation)
        }
    }

    public enum Priority: Int, Sendable, CaseIterable, Hashable {
        case unset = 0
        case low = 1
        case medium = 2
        case high = 3
        case urgent = 4
        case doNow = 5

        /// Human-readable label for priority menus. `.doNow` reads as
        /// "Urgent" - Vikunja's fifth priority level, but the app gives it
        /// no UI treatment distinct from `.urgent`.
        public var displayName: String {
            switch self {
            case .unset: "None"
            case .low: "Low"
            case .medium: "Medium"
            case .high: "High"
            case .urgent, .doNow: "Urgent"
            }
        }

        /// Every case a priority-picker menu should offer, in order - all of
        /// `allCases` except `.doNow`, which `displayName` already folds into
        /// `.urgent` and which no picker lets a user choose directly.
        public static var selectable: [Priority] {
            allCases.filter { $0 != .doNow }
        }
    }
}

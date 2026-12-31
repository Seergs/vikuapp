import Foundation

/// A deleted task or project, named by its server ID so it can be restored
/// after its local copy is gone.
public enum TrashItem: Hashable, Sendable {
    case task(remoteID: Int)
    case project(remoteID: Int)
}

/// How long the server keeps an item in its trash before deleting it for good.
public enum TrashRetention {
    public static let days = 30

    public static func expiry(deletedAt: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: days, to: deletedAt) ?? deletedAt
    }
}

/// A task in the server's trash.
public struct TrashedTask: Identifiable, Equatable, Sendable {
    public let task: VikunjaTask
    public let deletedAt: Date
    /// `nil` when the server no longer knows who deleted it.
    public let deletedBy: User?

    public var id: EntityID {
        task.id
    }

    public init(task: VikunjaTask, deletedAt: Date, deletedBy: User? = nil) {
        self.task = task
        self.deletedAt = deletedAt
        self.deletedBy = deletedBy
    }
}

/// A project in the server's trash. Restoring it also restores `subprojects`.
public struct TrashedProject: Identifiable, Equatable, Sendable {
    /// A project that went to the trash together with its parent.
    public struct Subproject: Identifiable, Equatable, Sendable {
        public let id: EntityID
        public let title: String
        public let parentID: EntityID

        public init(id: EntityID, title: String, parentID: EntityID) {
            self.id = id
            self.title = title
            self.parentID = parentID
        }
    }

    public let project: Project
    public let subprojects: [Subproject]
    public let deletedAt: Date
    /// `nil` when the server no longer knows who deleted it.
    public let deletedBy: User?

    public var id: EntityID {
        project.id
    }

    public init(project: Project, subprojects: [Subproject] = [], deletedAt: Date, deletedBy: User? = nil) {
        self.project = project
        self.subprojects = subprojects
        self.deletedAt = deletedAt
        self.deletedBy = deletedBy
    }
}

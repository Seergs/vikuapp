import Foundation
import VikunjaCore
import VikunjaPersistence

struct ProjectWidgetSelection: Hashable, Sendable {
    let accountID: UUID
    let projectID: Int

    init(accountID: UUID, projectID: Int) {
        self.accountID = accountID
        self.projectID = projectID
    }

    init?(id: String) {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let accountID = UUID(uuidString: String(parts[0])),
              let projectID = Int(parts[1]), projectID > 0 else { return nil }
        self.init(accountID: accountID, projectID: projectID)
    }

    var id: String {
        "\(accountID.uuidString):\(projectID)"
    }
}

struct ProjectWidgetChoice: Sendable {
    let selection: ProjectWidgetSelection
    let projectName: String
    let accountName: String

    init?(project: Project, account: InstanceAccount) {
        guard !project.isArchived, let projectID = project.id.remoteValue, projectID > 0 else { return nil }
        self.selection = ProjectWidgetSelection(accountID: account.id, projectID: projectID)
        self.projectName = project.title
        self.accountName = account.displayName
    }
}

struct ProjectWidgetTask: Identifiable, Sendable {
    let id: Int
    let title: String
    let dueDate: Date?
    let isOverdue: Bool
}

struct ProjectWidgetContent: Sendable {
    /// A timeline only needs enough candidates to fill the tallest widget
    /// at the minimum row height. The view determines how many fit.
    private static let taskLimit = 24

    let selection: ProjectWidgetSelection?
    let title: String
    var connectionName: String?
    let colorHex: String
    let pendingCount: Int
    let tasks: [ProjectWidgetTask]
    let hasPendingChanges: Bool
    let isStale: Bool

    static func make(
        selection: ProjectWidgetSelection,
        project: Project,
        snapshot: LocalTaskSnapshot,
        now: Date,
        isStale: Bool,
    ) -> Self {
        let startOfDay = Calendar.current.startOfDay(for: now)
        let pending = snapshot.tasks.compactMap { task -> ProjectWidgetTask? in
            guard !task.isDone, task.projectID == project.id, let id = task.id.remoteValue else { return nil }
            return ProjectWidgetTask(
                id: id, title: task.title, dueDate: task.dueDate,
                isOverdue: task.dueDate.map { $0 < startOfDay } ?? false,
            )
        }
        let ordered = pending.sorted { lhs, rhs in
            switch (lhs.dueDate, rhs.dueDate) {
            case let (left?, right?) where left != right: left < right
            case (_?, nil): true
            case (nil, _?): false
            default: lhs.id < rhs.id
            }
        }
        return Self(
            selection: selection, title: project.title, colorHex: project.hexColor,
            pendingCount: ordered.count, tasks: Array(ordered.prefix(taskLimit)),
            hasPendingChanges: snapshot.hasPendingChanges, isStale: isStale,
        )
    }

    func rowsThatFit(in slots: Int) -> Int {
        let footerSlots = pendingCount > min(slots, tasks.count) ? 1 : 0
        return min(tasks.count, max(0, slots - footerSlots))
    }

    static let placeholder = Self(
        selection: nil, title: String(localized: "Studio", bundle: .module), colorHex: "#196AFF", pendingCount: 4,
        tasks: [
            ProjectWidgetTask(
                id: 1, title: String(localized: "Review the sketches", bundle: .module),
                dueDate: .now, isOverdue: false,
            ),
            ProjectWidgetTask(
                id: 2, title: String(localized: "Send the brief", bundle: .module),
                dueDate: nil, isOverdue: false,
            ),
            ProjectWidgetTask(
                id: 3, title: String(localized: "Organize the reference photos", bundle: .module),
                dueDate: nil, isOverdue: false,
            ),
            ProjectWidgetTask(
                id: 4, title: String(localized: "Check print proofs", bundle: .module),
                dueDate: nil, isOverdue: false,
            ),
        ],
        hasPendingChanges: false, isStale: false,
    )
}

enum ProjectWidgetState: Sendable {
    case selectProject
    case accountRemoved
    case projectUnavailable
    case waitingForSync
    case needsAuth
    case unavailable
    case content(ProjectWidgetContent)
}

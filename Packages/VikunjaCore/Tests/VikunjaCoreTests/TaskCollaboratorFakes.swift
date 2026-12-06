import Foundation
@testable import VikunjaCore

/// Shared task and project repository test doubles.
final class FakeTaskRepository: TaskRepositoryProtocol, @unchecked Sendable {
    var tasks: [VikunjaTask] = []
    var fetchError: VikunjaError?
    /// Project ids whose `fetchTasks` call fails, independent of `fetchError`.
    var failingProjectIDs: Set<Int> = []
    var createError: VikunjaError?
    var updateError: VikunjaError?
    var deleteError: VikunjaError?
    private(set) var updatedTasks: [VikunjaTask] = []
    private(set) var deletedIDs: [Int] = []

    private let fetchedLock = NSLock()
    private var _fetchedProjectIDs: [Int] = []
    /// Project ids `fetchTasks` was called with. Locked because
    /// `AccountTaskLoader` fetches projects concurrently.
    var fetchedProjectIDs: [Int] {
        fetchedLock.lock()
        defer { fetchedLock.unlock() }
        return _fetchedProjectIDs
    }

    var beforeFetchTasks: (@Sendable () async throws -> Void)?

    func fetchTasks(projectID: EntityID) async throws -> [VikunjaTask] {
        try await beforeFetchTasks?()
        if let remoteProjectID = projectID.remoteValue {
            fetchedLock.withLock { _fetchedProjectIDs.append(remoteProjectID) }
        }
        if let fetchError {
            throw fetchError
        }
        if let remoteProjectID = projectID.remoteValue, failingProjectIDs.contains(remoteProjectID) {
            throw VikunjaError.network("offline")
        }
        return tasks.filter { $0.projectID == projectID }
    }

    func fetchTask(id: EntityID) async throws -> VikunjaTask {
        guard let task = tasks.first(where: { $0.id == id }) else { throw VikunjaError.notFound }
        return task
    }

    func create(_ task: VikunjaTask) async throws -> VikunjaTask {
        if let createError {
            throw createError
        }
        tasks.append(task)
        return task
    }

    func update(_ task: VikunjaTask) async throws -> VikunjaTask {
        if let updateError {
            throw updateError
        }
        updatedTasks.append(task)
        return task
    }

    func delete(id: EntityID) async throws {
        if let deleteError {
            throw deleteError
        }
        if let remoteID = id.remoteValue {
            deletedIDs.append(remoteID)
        }
        tasks.removeAll { $0.id == id }
    }

    func searchTasks(query: String) async throws -> [VikunjaTask] {
        tasks.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }
}

final class FakeProjectRepository: ProjectRepositoryProtocol, @unchecked Sendable {
    var projects: [Project] = []
    var fetchError: VikunjaError?

    func fetchProjects() async throws -> [Project] {
        if let fetchError {
            throw fetchError
        }
        return projects
    }

    func fetchProject(id: EntityID) async throws -> Project {
        guard let project = projects.first(where: { $0.id == id }) else { throw VikunjaError.notFound }
        return project
    }

    func create(_ project: Project) async throws -> Project {
        project
    }

    func update(_ project: Project) async throws -> Project {
        project
    }

    func delete(id: EntityID) async throws {
        projects.removeAll { $0.id == id }
    }
}

final class FakeLabelRepository: LabelRepositoryProtocol, @unchecked Sendable {
    var labels: [Label] = []
    var addError: VikunjaError?
    var removeError: VikunjaError?
    private(set) var addedLabelIDs: [(labelID: EntityID, taskID: EntityID)] = []
    private(set) var removedLabelIDs: [(labelID: EntityID, taskID: EntityID)] = []

    func fetchLabels() async throws -> [Label] {
        labels
    }

    func create(_ label: Label) async throws -> Label {
        label
    }

    func update(_ label: Label) async throws -> Label {
        label
    }

    func delete(id: EntityID) async throws {
        labels.removeAll { $0.id == id }
    }

    func addLabel(_ labelID: EntityID, toTask taskID: EntityID) async throws {
        if let addError {
            throw addError
        }
        addedLabelIDs.append((labelID, taskID))
    }

    func removeLabel(_ labelID: EntityID, fromTask taskID: EntityID) async throws {
        if let removeError {
            throw removeError
        }
        removedLabelIDs.append((labelID, taskID))
    }
}

final class FakeTaskRelationRepository: TaskRelationRepositoryProtocol, @unchecked Sendable {
    struct RecordedRelation: Sendable {
        let kind: RelationKind
        let otherTaskID: EntityID
        let taskID: EntityID
    }

    var addError: VikunjaError?
    private(set) var addedRelations: [RecordedRelation] = []

    func addRelation(kind: RelationKind, otherTaskID: EntityID, toTask taskID: EntityID) async throws {
        if let addError {
            throw addError
        }
        addedRelations.append(RecordedRelation(kind: kind, otherTaskID: otherTaskID, taskID: taskID))
    }

    func removeRelation(kind: RelationKind, otherTaskID: EntityID, fromTask taskID: EntityID) async throws {}
}

@MainActor
final class FakeToastPresenter: ToastPresenting {
    struct Message {
        let message: String
        let style: ToastStyle
        let action: ToastAction?
    }

    private(set) var shown: [Message] = []

    func show(_ message: String, style: ToastStyle) {
        show(message, style: style, action: nil)
    }

    func show(_ message: String, style: ToastStyle, action: ToastAction?) {
        shown.append(Message(message: message, style: style, action: action))
    }
}

@MainActor
final class FakeHapticPresenter: HapticFeedbackPresenting {
    private(set) var played: [HapticStyle] = []

    func play(_ style: HapticStyle) {
        played.append(style)
    }
}

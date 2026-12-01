import Foundation
@testable import Tasks
import VikunjaCore

final class FakeTaskRepository: TaskRepositoryProtocol, @unchecked Sendable {
    var tasks: [VikunjaTask] = []
    var fetchError: VikunjaError?
    var createError: VikunjaError?
    var updateError: VikunjaError?
    var deleteError: VikunjaError?
    var searchError: VikunjaError?
    var searchResults: [VikunjaTask] = []
    var updatedTasks: [VikunjaTask] = []
    var beforeUpdateReturns: (@Sendable () async throws -> Void)?
    var beforeCreateReturns: (@Sendable () async throws -> Void)?
    var beforeFetchTaskReturns: (@Sendable () async throws -> Void)?
    var afterDelete: (@Sendable () async -> Void)?
    /// Artificial delay before `fetchTask(id:)` returns — lets tests simulate
    /// a slower, earlier-issued `load()` that resolves after a faster edit
    /// issued while it was still in flight.
    var fetchTaskDelay: Duration?
    private var nextID = 1000

    func fetchTasks(projectID: EntityID) async throws -> [VikunjaTask] {
        if let fetchError {
            throw fetchError
        }
        return tasks.filter { $0.projectID == projectID }
    }

    func fetchTask(id: EntityID) async throws -> VikunjaTask {
        // Snapshot before the delay, not after — mirrors a real slow request:
        // the response body reflects server state as of when the server
        // processed it, not whatever's changed by the time it reaches the
        // client. Reading `tasks` after the sleep would let a same-second
        // `update(_:)` from a concurrent edit "fix" this response, which
        // isn't how the real race a delayed `fetchTask` is standing in for
        // actually plays out.
        let snapshotError = fetchError
        let snapshotTask = tasks.first(where: { $0.id == id })
        if let fetchTaskDelay {
            try? await Task.sleep(for: fetchTaskDelay)
        }
        try await beforeFetchTaskReturns?()
        if let snapshotError {
            throw snapshotError
        }
        guard let task = snapshotTask else {
            throw VikunjaError.notFound
        }
        return task
    }

    func create(_ task: VikunjaTask) async throws -> VikunjaTask {
        if let createError {
            throw createError
        }
        try await beforeCreateReturns?()
        // Mirrors the real API: the server assigns the id. Relations/labels
        // aren't accepted in the create body, so they're dropped here too —
        // reminders, unlike those, ride along in the create body (see
        // `TaskMapper.toDTO`'s doc comment), so they're carried through.
        let created = VikunjaTask(
            id: .remote(nextID),
            title: task.title,
            description: task.description,
            isDone: task.isDone,
            dueDate: task.dueDate,
            priority: task.priority,
            projectID: task.projectID,
            reminders: task.reminders,
        )
        nextID += 1
        tasks.append(created)
        return created
    }

    func update(_ task: VikunjaTask) async throws -> VikunjaTask {
        updatedTasks.append(task)
        try await beforeUpdateReturns?()
        if let updateError {
            throw updateError
        }
        // Mirrors the real API: an update's response doesn't echo relations
        // back (see `TaskDetailViewModel.toggleDone()`'s doc comment).
        var updated = task
        updated.subtasks = []
        updated.dependsOn = []
        updated.blocks = []
        updated.otherRelations = [:]
        return updated
    }

    func delete(id: EntityID) async throws {
        if let deleteError {
            throw deleteError
        }
        tasks.removeAll { $0.id == id }
        await afterDelete?()
    }

    func searchTasks(query _: String) async throws -> [VikunjaTask] {
        if let searchError {
            throw searchError
        }
        return searchResults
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
        guard let project = projects.first(where: { $0.id == id }) else {
            throw VikunjaError.notFound
        }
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

@MainActor
final class FakeQuickAddContext: QuickAddContextTracking {
    private(set) var scopes: [Project] = []
    var preselectedProjectID: EntityID? {
        scopes.last?.id
    }

    var preselectedProject: Project? {
        scopes.last
    }

    func enterProjectScope(_ project: Project) {
        scopes.append(project)
    }

    func exitProjectScope(_ project: Project) {
        if let index = scopes.lastIndex(where: { $0.id == project.id }) {
            scopes.remove(at: index)
        }
    }
}

@MainActor
final class FakeTaskChangeBroadcaster: TaskChangeBroadcasting {
    private(set) var lastCreatedTask: TaskCreatedEvent?

    func taskCreated(projectID: EntityID) {
        lastCreatedTask = TaskCreatedEvent(projectID: projectID)
    }
}

final class FakeLabelRepository: LabelRepositoryProtocol, @unchecked Sendable {
    var labels: [Label] = []
    var addedLabelIDs: [(labelID: EntityID, taskID: EntityID)] = []
    var removedLabelIDs: [(labelID: EntityID, taskID: EntityID)] = []
    var fetchError: VikunjaError?
    var createError: VikunjaError?
    var addError: VikunjaError?
    var removeError: VikunjaError?
    var createdLabelID: EntityID?
    var labelAfterAttachment: Label?
    var aliases: [EntityID: EntityID] = [:]
    private var nextID = 100

    func fetchLabels() async throws -> [Label] {
        if let fetchError {
            throw fetchError
        }
        return labels
    }

    func fetchLabelCatalog() async throws -> LabelCatalog {
        try await LabelCatalog(labels: fetchLabels(), aliases: aliases)
    }

    func create(_ label: Label) async throws -> Label {
        if let createError {
            throw createError
        }
        let created = Label(id: createdLabelID ?? .remote(nextID), title: label.title, hexColor: label.hexColor)
        nextID += 1
        labels.append(created)
        return created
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
        if let labelAfterAttachment {
            aliases[labelID] = labelAfterAttachment.id
            labels.removeAll { $0.id == labelID }
            labels.append(labelAfterAttachment)
        }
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

    var addedRelations: [RecordedRelation] = []
    var removedRelations: [RecordedRelation] = []
    var addError: VikunjaError?
    var removeError: VikunjaError?

    func addRelation(kind: RelationKind, otherTaskID: EntityID, toTask taskID: EntityID) async throws {
        if let addError {
            throw addError
        }
        addedRelations.append(RecordedRelation(kind: kind, otherTaskID: otherTaskID, taskID: taskID))
    }

    func removeRelation(kind: RelationKind, otherTaskID: EntityID, fromTask taskID: EntityID) async throws {
        if let removeError {
            throw removeError
        }
        removedRelations.append(RecordedRelation(kind: kind, otherTaskID: otherTaskID, taskID: taskID))
    }
}

final class FakeTaskCommentRepository: TaskCommentRepositoryProtocol, @unchecked Sendable {
    var comments: [TaskComment] = []
    var isLocalOnly = false
    var lastSuccessfulDownloadAt: Date? = Date(timeIntervalSince1970: 1_700_000_000)

    func fetchCommentSnapshot(taskID: EntityID) async throws -> TaskCommentSnapshot {
        let downloadedAt = lastSuccessfulDownloadAt
        let comments = try await fetchComments(taskID: taskID)
        return TaskCommentSnapshot(comments: comments, lastSuccessfulDownloadAt: downloadedAt, isLocalOnly: isLocalOnly)
    }

    var fetchError: VikunjaError?
    var addError: VikunjaError?
    var updateError: VikunjaError?
    var deleteError: VikunjaError?
    /// Artificial delay before `fetchComments(taskID:)` returns — lets tests
    /// simulate a slower, earlier-issued `loadComments()` that resolves after
    /// a faster `addComment(_:)`/`deleteComment(_:)` issued while it was
    /// still in flight.
    var fetchCommentsDelay: Duration?
    private var nextID = 100

    func fetchComments(taskID _: EntityID) async throws -> [TaskComment] {
        // Snapshot before the delay — see `FakeTaskRepository.fetchTask`'s
        // comment for why.
        let snapshotError = fetchError
        let snapshot = comments
        if let fetchCommentsDelay {
            try? await Task.sleep(for: fetchCommentsDelay)
        }
        if let snapshotError {
            throw snapshotError
        }
        return snapshot
    }

    func addComment(_ text: String, toTask _: EntityID) async throws -> TaskComment {
        if let addError {
            throw addError
        }
        let created = TaskComment(
            id: .remote(nextID),
            comment: text,
            author: User(id: 1, username: "me"),
            created: Date(),
            updated: Date(),
        )
        nextID += 1
        comments.append(created)
        return created
    }

    func updateComment(_ commentID: EntityID, text: String, onTask _: EntityID) async throws -> TaskComment {
        if let updateError {
            throw updateError
        }
        guard let index = comments.firstIndex(where: { $0.id == commentID }) else {
            throw VikunjaError.notFound
        }
        comments[index].comment = text
        comments[index].updated = Date()
        return comments[index]
    }

    func deleteComment(_ commentID: EntityID, fromTask _: EntityID) async throws {
        if let deleteError {
            throw deleteError
        }
        comments.removeAll { $0.id == commentID }
    }
}

final class FakeTaskAttachmentRepository: TaskAttachmentRepositoryProtocol, @unchecked Sendable {
    var cachedSnapshot: TaskAttachmentSnapshot?
    var cacheError: (any Error)?
    var onFetch: (@Sendable () async -> Void)?
    var onDownload: (@Sendable () async -> Void)?
    var attachments: [TaskAttachment] = []
    var downloadData: [Int: Data] = [:]
    var fetchError: (any Error)?
    var uploadError: (any Error)?
    var confirmsUpload = true
    var downloadError: VikunjaError?
    var deleteError: VikunjaError?
    struct RecordedUpload: Sendable {
        let fileName: String
        let mimeType: String
        let size: Int
        let taskID: Int
    }

    private(set) var uploaded: [RecordedUpload] = []
    private(set) var downloadedPreviewSizes: [AttachmentPreviewSize?] = []
    private var nextID = 100

    func cachedAttachmentSnapshot(taskID: Int) async throws -> TaskAttachmentSnapshot? {
        if let cacheError {
            throw cacheError
        }
        return cachedSnapshot
    }

    func fetchAttachments(taskID _: Int) async throws -> [TaskAttachment] {
        let response = attachments
        await onFetch?()
        if let fetchError {
            throw fetchError
        }
        return response
    }

    func uploadAttachment(
        data: Data,
        fileName: String,
        mimeType: String,
        toTask taskID: Int,
    ) async throws -> [TaskAttachment] {
        if let uploadError {
            throw uploadError
        }
        uploaded.append(RecordedUpload(fileName: fileName, mimeType: mimeType, size: data.count, taskID: taskID))
        guard confirmsUpload else { return [] }
        let created = TaskAttachment(
            id: nextID,
            taskID: taskID,
            fileName: fileName,
            mimeType: mimeType,
            sizeBytes: data.count,
            created: Date(),
            createdBy: User(id: 1, username: "me"),
        )
        nextID += 1
        attachments.append(created)
        return [created]
    }

    func downloadAttachment(
        _ id: Int,
        fromTask _: Int,
        previewSize: AttachmentPreviewSize?,
    ) async throws -> Data {
        downloadedPreviewSizes.append(previewSize)
        await onDownload?()
        if let downloadError {
            throw downloadError
        }
        return downloadData[id] ?? Data()
    }

    func deleteAttachment(_ id: Int, fromTask _: Int) async throws {
        if let deleteError {
            throw deleteError
        }
        attachments.removeAll { $0.id == id }
    }
}

final class FakeToastPresenter: ToastPresenting, @unchecked Sendable {
    private(set) var shownMessages: [(message: String, style: ToastStyle)] = []

    func show(_ message: String, style: ToastStyle) {
        shownMessages.append((message, style))
    }
}

final class FakeHapticPresenter: HapticFeedbackPresenting, @unchecked Sendable {
    private(set) var played: [HapticStyle] = []

    func play(_ style: HapticStyle) {
        played.append(style)
    }
}

@MainActor
final class FakeDefaultProjectCache: DefaultProjectCaching {
    var stored: CachedDefaultProject?
    private(set) var writes: [CachedDefaultProject?] = []

    func cachedDefaultProject() -> CachedDefaultProject? {
        stored
    }

    func setCachedDefaultProject(_ project: CachedDefaultProject?) {
        stored = project
        writes.append(project)
    }
}

let fakeAccountID = UUID()

@MainActor
final class FakeNotificationSettingsStore: NotificationSettingsStore {
    private var allSettings: [InstanceAccount.ID: NotificationSettings]

    init(settings: NotificationSettings = NotificationSettings(), accountID: InstanceAccount.ID = fakeAccountID) {
        self.allSettings = [accountID: settings]
    }

    func settings(for accountID: InstanceAccount.ID) -> NotificationSettings {
        allSettings[accountID] ?? NotificationSettings()
    }

    func save(_ settings: NotificationSettings, for accountID: InstanceAccount.ID) {
        allSettings[accountID] = settings
    }
}

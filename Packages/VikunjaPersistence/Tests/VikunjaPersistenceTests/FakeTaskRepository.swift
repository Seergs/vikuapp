import Foundation
import VikunjaCore

final class FakeTaskRepository: TaskRepositoryProtocol, TaskBulkUpdateRepositoryProtocol, @unchecked Sendable {
    var tasks: [VikunjaTask] = []
    /// Overrides a project's endpoint response. Useful for virtual projects,
    /// whose returned tasks still point at their real owning project.
    var tasksByProjectID: [Int: [VikunjaTask]] = [:]
    var fetchError: Error?
    var fetchTaskError: Error?
    var fetchTaskResponse: (@Sendable (EntityID) async throws -> VikunjaTask)?
    /// Lets a test fail one project's fetch while another project's still
    /// succeeds, mirroring one endpoint erroring mid-`pullTasks()`.
    var fetchErrorsByProjectID: [Int: Error] = [:]
    var createError: Error?
    var updateError: Error?
    var updateResponse: VikunjaTask?
    var bulkUpdateError: Error?
    var beforeBulkUpdateResponse: (@Sendable () async throws -> Void)?
    var beforeUpdateResponse: (@Sendable () async throws -> Void)?
    var beforeCreateResponse: (@Sendable () async throws -> Void)?
    var beforeFetchTasksResponse: (@Sendable () async throws -> Void)?
    private(set) var bulkUpdateCalls: [(ids: [EntityID], change: TaskBulkChange)] = []
    var completionCalls: [(ids: [EntityID], isDone: Bool)] {
        bulkUpdateCalls.compactMap { call in
            guard case let .completion(isDone) = call.change else { return nil }
            return (call.ids, isDone)
        }
    }

    var dueDateCalls: [(ids: [EntityID], dueDate: Date)] {
        bulkUpdateCalls.compactMap { call in
            guard case let .dueDate(dueDate) = call.change else { return nil }
            return (call.ids, dueDate)
        }
    }

    var deleteError: Error?
    var beforeDeleteResponse: (@Sendable () async throws -> Void)?
    var searchError: Error?
    private(set) var createdTasks: [VikunjaTask] = []
    private(set) var updatedTasks: [VikunjaTask] = []
    private(set) var deletedIDs: [Int] = []
    private(set) var fetchTasksCallCount = 0
    private var nextRemoteID = 100

    func fetchTasks(projectID: EntityID) async throws -> [VikunjaTask] {
        fetchTasksCallCount += 1
        try await beforeFetchTasksResponse?()
        if let fetchError {
            throw fetchError
        }
        if let remoteID = projectID.remoteValue, let error = fetchErrorsByProjectID[remoteID] {
            throw error
        }
        if let remoteID = projectID.remoteValue, let response = tasksByProjectID[remoteID] {
            return response
        }
        return tasks.filter { $0.projectID == projectID }
    }

    func fetchTask(id: EntityID) async throws -> VikunjaTask {
        if let fetchTaskError {
            throw fetchTaskError
        }
        if let fetchError {
            throw fetchError
        }
        if let fetchTaskResponse {
            return try await fetchTaskResponse(id)
        }
        guard let task = tasks.first(where: { $0.id == id }) else {
            throw VikunjaError.notFound
        }
        return task
    }

    /// Mirrors `FakeProjectRepository.create` - also adds the created task
    /// to `tasks`, like a real server would list it back on the very next
    /// `fetchTasks()` call. Stamps `updated` like a real create response
    /// would, so conflict-detection tests have something to compare against.
    /// A missing description comes back as an empty string, also like the server.
    func create(_ task: VikunjaTask) async throws -> VikunjaTask {
        if let createError {
            throw createError
        }
        createdTasks.append(task)
        let remoteID = nextRemoteID
        nextRemoteID += 1
        let created = VikunjaTask(
            id: .remote(remoteID),
            title: task.title,
            description: task.description ?? "",
            isDone: task.isDone,
            dueDate: task.dueDate,
            priority: task.priority,
            projectID: task.projectID,
            reminders: task.reminders,
            updated: Date(),
        )
        tasks.append(created)
        try await beforeCreateResponse?()
        return created
    }

    func update(_ task: VikunjaTask) async throws -> VikunjaTask {
        if let updateError {
            throw updateError
        }
        updatedTasks.append(task)
        var updated = updateResponse ?? task
        updated.updated = Date()
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            if updateResponse == nil {
                updated.labels = tasks[index].labels
                updated.subtasks = tasks[index].subtasks
                updated.dependsOn = tasks[index].dependsOn
                updated.blocks = tasks[index].blocks
                updated.otherRelations = tasks[index].otherRelations
            }
            tasks[index] = updated
        }
        try await beforeUpdateResponse?()
        return updated
    }

    func apply(_ change: TaskBulkChange, toTaskIDs taskIDs: [EntityID]) async throws -> [VikunjaTask] {
        bulkUpdateCalls.append((taskIDs, change))
        if let bulkUpdateError {
            try await beforeBulkUpdateResponse?()
            throw bulkUpdateError
        }
        var result: [VikunjaTask] = []
        for id in taskIDs {
            guard let index = tasks.firstIndex(where: { $0.id == id }) else { throw VikunjaError.notFound }
            switch change {
            case let .completion(isDone): tasks[index].isDone = isDone
            case let .dueDate(dueDate): tasks[index].dueDate = dueDate
            }
            tasks[index].updated = Date()
            result.append(tasks[index])
        }
        try await beforeBulkUpdateResponse?()
        return result
    }

    func delete(id: EntityID) async throws {
        try await beforeDeleteResponse?()
        if let deleteError {
            throw deleteError
        }
        if let remoteID = id.remoteValue {
            deletedIDs.append(remoteID)
        }
        tasks.removeAll { $0.id == id }
    }

    func searchTasks(query: String) async throws -> [VikunjaTask] {
        if let searchError {
            throw searchError
        }
        return tasks.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }
}

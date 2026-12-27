#if DEBUG
import Foundation
import VikunjaCore

actor UITestTaskRepository: TaskRepositoryProtocol, TaskBulkUpdateRepositoryProtocol {
    private let file: UITestStateFile<UITestServerCollection<ServerTask>>
    private var state: UITestServerCollection<ServerTask>

    private let conditions: UITestServerConditions
    private let baseURL: URL

    init(
        directory: URL, seed: UITestScenario?, secondInstance: Bool,
        conditions: UITestServerConditions, baseURL: URL,
    ) throws {
        self.conditions = conditions
        self.baseURL = baseURL
        let file = UITestStateFile<UITestServerCollection<ServerTask>>(
            url: directory.appendingPathComponent("tasks.json"),
        )
        self.state = try file.load(seed: seed.map { scenario in
            let tasks = scenario == .empty
                ? []
                : UITestFixtures.tasks(secondInstance: secondInstance, scenario: scenario)
            return try UITestServerCollection(records: tasks.map { try ServerTask($0) })
        })
        self.file = file
    }

    func fetchTasks(projectID: EntityID) async throws -> [VikunjaTask] {
        try await conditions.beforeRequest(.readTasks, at: baseURL)
        if projectID == UITestFixtures.favoritesProject.id {
            return state.records.filter { UITestFixtures.favoriteTaskIDs.contains($0.id) }.map(\.model)
        }
        return state.records.filter { $0.projectID == projectID.remoteValue }.map(\.model)
    }

    func fetchTask(id: EntityID) async throws -> VikunjaTask {
        try await conditions.beforeRequest(.readTasks, at: baseURL)
        guard let task = state.records.first(where: { $0.id == id.remoteValue }) else { throw VikunjaError.notFound }
        return task.model
    }

    func searchTasks(query: String) async throws -> [VikunjaTask] {
        try await conditions.beforeRequest(.readTasks, at: baseURL)
        return state.records.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }.map(\.model)
    }

    func create(_ task: VikunjaTask) async throws -> VikunjaTask {
        try await beginMutation(.createTask)
        return try file.update(&state) {
            let created = try ServerTask(task, id: $0.nextID, updated: Date())
            $0.nextID += 1
            $0.records.append(created)
            $0.recordApplied(.createTask)
            return created.model
        }
    }

    func update(_ task: VikunjaTask) async throws -> VikunjaTask {
        try await beginMutation(.updateTask)
        guard let index = state.records.firstIndex(where: { $0.id == task.id.remoteValue }) else {
            throw VikunjaError.notFound
        }
        let updated = try ServerTask(task, updated: Date())
        try file.update(&state) {
            $0.records[index] = updated
            $0.recordApplied(.updateTask)
        }
        return updated.model
    }

    func delete(id: EntityID) async throws {
        try await beginMutation(.deleteTask)
        try file.update(&state) {
            $0.records.removeAll { $0.id == id.remoteValue }
            $0.recordApplied(.deleteTask)
        }
    }

    func apply(_ change: TaskBulkChange, toTaskIDs taskIDs: [EntityID]) async throws -> [VikunjaTask] {
        try await beginMutation(.bulkUpdateTasks)
        let ids = try Set(taskIDs.map { try $0.requiredUITestRemoteID() })
        guard ids.isSubset(of: Set(state.records.map(\.id))) else { throw VikunjaError.notFound }
        return try file.update(&state) { state in
            state.recordApplied(.bulkUpdateTasks)
            let updated = Date()
            return state.records.indices.filter { ids.contains(state.records[$0].id) }.map { index in
                switch change {
                case let .completion(isDone): state.records[index].isDone = isDone
                case let .dueDate(date): state.records[index].dueDate = date
                }
                state.records[index].updated = updated
                return state.records[index].model
            }
        }
    }

    func addRelation(kind: RelationKind, otherTaskID: EntityID, toTask taskID: EntityID) async throws {
        try await beginMutation(.addRelation)
        guard let index = state.records.firstIndex(where: { $0.id == taskID.remoteValue }),
              let other = state.records.first(where: { $0.id == otherTaskID.remoteValue })
        else { throw VikunjaError.notFound }
        let relation = try ServerRelation(TaskRelation(
            id: .remote(other.id), title: other.title, isDone: other.isDone, projectID: .remote(other.projectID),
        ))
        try file.update(&state) {
            $0.records[index].relations[kind, default: []].append(relation)
            $0.recordApplied(.addRelation)
        }
    }

    private func beginMutation(_ operation: UITestServerConditions.Operation) async throws {
        try Task.checkCancellation()
        try file.update(&state) { $0.recordAttempt(operation) }
        try await conditions.beforeRequest(operation, at: baseURL)
        try Task.checkCancellation()
    }

    func controlSnapshot() throws -> Data {
        try JSONEncoder().encode(state)
    }

    func removeRemoteTask(taskID: Int) throws {
        try file.update(&state) { $0.records.removeAll { $0.id == taskID } }
    }

    func editRemotePriority(taskID: Int, priority: VikunjaTask.Priority) throws {
        guard let index = state.records.firstIndex(where: { $0.id == taskID }) else {
            throw VikunjaError.notFound
        }
        try file.update(&state) {
            $0.records[index].priority = priority.rawValue
            $0.records[index].updated = Date()
        }
    }
}

private nonisolated struct ServerTask: Codable, Sendable {
    let id: Int
    let title: String
    let description: String?
    var isDone: Bool
    var dueDate: Date?
    var priority: Int
    let projectID: Int
    let labels: [ServerLabel]
    var relations: [RelationKind: [ServerRelation]]
    let reminders: [TaskReminder]
    var updated: Date?

    init(_ task: VikunjaTask, id: Int? = nil, updated: Date? = nil) throws {
        self.id = try id ?? task.id.requiredUITestRemoteID()
        self.title = task.title
        self.description = task.description
        self.isDone = task.isDone
        self.dueDate = task.dueDate
        self.priority = task.priority.rawValue
        self.projectID = try task.projectID.requiredUITestRemoteID()
        self.labels = try task.labels.map(ServerLabel.init)
        var relations = task.otherRelations
        relations[.subtask] = task.subtasks
        relations[.blocked] = task.dependsOn
        relations[.blocking] = task.blocks
        self.relations = try relations.mapValues { try $0.map(ServerRelation.init) }
        self.reminders = task.reminders
        self.updated = updated ?? task.updated
    }

    var model: VikunjaTask {
        var relations = relations.mapValues { $0.map(\.model) }
        let subtasks = relations.removeValue(forKey: .subtask) ?? []
        let dependsOn = relations.removeValue(forKey: .blocked) ?? []
        let blocks = relations.removeValue(forKey: .blocking) ?? []
        return VikunjaTask(
            id: .remote(id), title: title, description: description, isDone: isDone, dueDate: dueDate,
            priority: VikunjaTask.Priority(rawValue: priority) ?? .unset, projectID: .remote(projectID),
            labels: labels.map(\.model), subtasks: subtasks, dependsOn: dependsOn, blocks: blocks,
            otherRelations: relations, reminders: reminders, updated: updated,
        )
    }
}

private nonisolated struct ServerLabel: Codable, Sendable {
    let id: Int
    let title: String
    let hexColor: String

    init(_ label: Label) throws {
        self.id = try label.id.requiredUITestRemoteID()
        self.title = label.title
        self.hexColor = label.hexColor
    }

    var model: Label {
        Label(id: .remote(id), title: title, hexColor: hexColor)
    }
}

private nonisolated struct ServerRelation: Codable, Sendable {
    let id: Int
    let title: String
    let isDone: Bool
    let projectID: Int

    init(_ relation: TaskRelation) throws {
        self.id = try relation.id.requiredUITestRemoteID()
        self.title = relation.title
        self.isDone = relation.isDone
        self.projectID = try relation.projectID.requiredUITestRemoteID()
    }

    var model: TaskRelation {
        TaskRelation(id: .remote(id), title: title, isDone: isDone, projectID: .remote(projectID))
    }
}
#endif

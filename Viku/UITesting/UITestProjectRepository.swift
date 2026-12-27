#if DEBUG
import Foundation
import VikunjaCore

actor UITestProjectRepository: ProjectRepositoryProtocol {
    private let file: UITestStateFile<UITestServerCollection<ServerProject>>
    private var state: UITestServerCollection<ServerProject>
    private let delaysProjectCreation: Bool

    private let conditions: UITestServerConditions
    private let baseURL: URL

    init(
        directory: URL, seed: Bool, secondInstance: Bool, includesFavorites: Bool,
        conditions: UITestServerConditions, baseURL: URL,
    ) throws {
        self.conditions = conditions
        self.baseURL = baseURL
        let arguments = ProcessInfo.processInfo.arguments
        let delayed = arguments.contains("-UITestSlowProjectCreation")
        self.delaysProjectCreation = delayed
        let file = UITestStateFile<UITestServerCollection<ServerProject>>(
            url: directory.appendingPathComponent("projects.json"),
        )
        let projects = seed ? Self.fixtures(
            secondInstance: secondInstance, longList: arguments.contains("-UITestLongProjectList"),
            delayed: delayed, includesFavorites: includesFavorites,
        ) : nil
        let initialState = try projects.map { projects in
            try UITestServerCollection(records: projects.map { try ServerProject($0) })
        }
        self.state = try file.load(seed: initialState)
        self.file = file
    }

    private static func fixtures(
        secondInstance: Bool, longList: Bool, delayed: Bool, includesFavorites: Bool,
    ) -> [Project] {
        if secondInstance {
            return [Project(id: 1, title: "UI Test Second Project")]
        }
        var projects = [
            Project(id: 1, title: "UI Test Project"),
            Project(id: 2, title: "UI Test Context Project"),
            UITestFixtures.savedFilterProject,
        ]
        if includesFavorites {
            projects.append(UITestFixtures.favoritesProject)
        }
        if longList {
            projects += (3 ... 32).map {
                Project(id: .remote($0), title: "UI Test Project \($0)", position: delayed ? Double($0) : 0)
            }
        }
        return projects
    }

    func fetchProjects() async throws -> [Project] {
        try await conditions.beforeRequest(.readProjects, at: baseURL)
        return state.records.map(\.model)
    }

    func fetchProject(id: EntityID) async throws -> Project {
        try await conditions.beforeRequest(.readProjects, at: baseURL)
        guard let project = state.records.first(where: { $0.id == id.remoteValue }) else { throw VikunjaError.notFound }
        return project.model
    }

    func create(_ project: Project) async throws -> Project {
        try await beginMutation(.createProject)
        if delaysProjectCreation {
            try await Task.sleep(for: .seconds(6))
        }
        try Task.checkCancellation()
        return try file.update(&state) {
            let created = try ServerProject(
                project, id: $0.nextID, position: delaysProjectCreation ? 18.5 : project.position, updated: Date(),
            )
            $0.nextID += 1
            $0.records.append(created)
            $0.recordApplied(.createProject)
            return created.model
        }
    }

    func update(_ project: Project) async throws -> Project {
        try await beginMutation(.updateProject)
        guard let index = state.records.firstIndex(where: { $0.id == project.id.remoteValue }) else {
            throw VikunjaError.notFound
        }
        let updated = try ServerProject(project, updated: Date())
        try file.update(&state) {
            $0.records[index] = updated
            $0.recordApplied(.updateProject)
        }
        return updated.model
    }

    func delete(id: EntityID) async throws {
        try await beginMutation(.deleteProject)
        try file.update(&state) {
            $0.records.removeAll { $0.id == id.remoteValue }
            $0.recordApplied(.deleteProject)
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
}

private nonisolated struct ServerProject: Codable, Sendable {
    let id: Int
    let title: String
    let description: String?
    let isArchived: Bool
    let isFavorite: Bool
    let parentProjectID: Int?
    let position: Double
    let hexColor: String
    let updated: Date?

    init(_ project: Project, id: Int? = nil, position: Double? = nil, updated: Date? = nil) throws {
        self.id = try id ?? project.id.requiredUITestRemoteID()
        self.title = project.title
        self.description = project.description
        self.isArchived = project.isArchived
        self.isFavorite = project.isFavorite
        self.parentProjectID = try project.parentProjectID?.requiredUITestRemoteID()
        self.position = position ?? project.position
        self.hexColor = project.hexColor
        self.updated = updated ?? project.updated
    }

    var model: Project {
        Project(
            id: .remote(id), title: title, description: description, isArchived: isArchived, isFavorite: isFavorite,
            parentProjectID: parentProjectID.map(EntityID.remote),
            position: position, hexColor: hexColor, updated: updated,
        )
    }
}
#endif

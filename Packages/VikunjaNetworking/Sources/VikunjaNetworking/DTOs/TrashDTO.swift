import Foundation

/// `GET /api/v2/tasks/deleted`: a task plus when and by whom it was deleted.
struct TrashedTaskDTO: Decodable {
    let task: TaskDTO
    let deletion: DeletionDTO

    init(from decoder: Decoder) throws {
        self.task = try TaskDTO(from: decoder)
        self.deletion = try DeletionDTO(from: decoder)
    }
}

/// `GET /api/v2/projects/deleted`: a project plus when and by whom it was
/// deleted, and the sub-projects that went with it.
struct TrashedProjectDTO: Decodable {
    let project: ProjectDTO
    let deletion: DeletionDTO
    /// Left out by the server when there are none.
    let subprojects: [TrashedSubprojectDTO]?

    private enum CodingKeys: String, CodingKey {
        case subprojects = "trashed_sub_projects"
    }

    init(from decoder: Decoder) throws {
        self.project = try ProjectDTO(from: decoder)
        self.deletion = try DeletionDTO(from: decoder)
        self.subprojects = try decoder.container(keyedBy: CodingKeys.self)
            .decodeIfPresent([TrashedSubprojectDTO].self, forKey: .subprojects)
    }
}

struct TrashedSubprojectDTO: Decodable {
    let id: Int
    let title: String
    let parentProjectId: Int

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case parentProjectId = "parent_project_id"
    }
}

struct DeletionDTO: Decodable {
    let deletedAt: Date
    let deletedBy: UserDTO?

    enum CodingKeys: String, CodingKey {
        case deletedAt = "deleted_at"
        case deletedBy = "deleted_by"
    }
}

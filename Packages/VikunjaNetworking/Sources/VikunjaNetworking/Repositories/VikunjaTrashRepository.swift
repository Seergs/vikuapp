import VikunjaCore

final class VikunjaTrashRepository: TrashRepositoryProtocol {
    private let client: APIClient

    init(client: APIClient) {
        self.client = client
    }

    func fetchTrashedTasks() async throws -> [TrashedTask] {
        let dtos: [TrashedTaskDTO] = try await client.sendAllPagesV2 {
            VikunjaEndpoints.trashedTasks(page: $0)
        }
        return dtos.map(TrashMapper.toDomain)
    }

    func fetchTrashedProjects() async throws -> [TrashedProject] {
        let dtos: [TrashedProjectDTO] = try await client.sendAllPagesV2 {
            VikunjaEndpoints.trashedProjects(page: $0)
        }
        return dtos.map(TrashMapper.toDomain)
    }
}

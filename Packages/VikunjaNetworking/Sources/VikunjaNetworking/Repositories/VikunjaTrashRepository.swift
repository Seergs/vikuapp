import VikunjaCore

final class VikunjaTrashRepository: TrashRepositoryProtocol {
    private let client: APIClient

    init(client: APIClient) {
        self.client = client
    }

    func fetchTrashedTasks() async throws -> [TrashedTask] {
        try await explainingRejectedToken {
            let dtos: [TrashedTaskDTO] = try await self.client.sendAllPagesV2 {
                VikunjaEndpoints.trashedTasks(page: $0)
            }
            return dtos.map(TrashMapper.toDomain)
        }
    }

    func fetchTrashedProjects() async throws -> [TrashedProject] {
        try await explainingRejectedToken {
            let dtos: [TrashedProjectDTO] = try await self.client.sendAllPagesV2 {
                VikunjaEndpoints.trashedProjects(page: $0)
            }
            return dtos.map(TrashMapper.toDomain)
        }
    }

    func restoreTask(id: EntityID) async throws {
        guard let id = id.remoteValue else { throw VikunjaError.notFound }
        try await explainingRejectedToken { try await self.client.send(VikunjaEndpoints.restoreTask(id: id)) }
    }

    func restoreProject(id: EntityID) async throws {
        guard let id = id.remoteValue else { throw VikunjaError.notFound }
        try await explainingRejectedToken { try await self.client.send(VikunjaEndpoints.restoreProject(id: id)) }
    }

    /// Tokens created before the trash existed don't include it, and the
    /// server rejects them with the same 401 as an invalid token. Checking the
    /// token itself avoids telling the person to sign in again.
    private func explainingRejectedToken<Value: Sendable>(
        _ request: @Sendable () async throws -> Value,
    ) async throws -> Value {
        do {
            return try await request()
        } catch VikunjaError.unauthorized {
            guard await (try? client.send(VikunjaEndpoints.testToken())) != nil else {
                throw VikunjaError.unauthorized
            }
            throw VikunjaError.missingTokenPermission
        }
    }
}

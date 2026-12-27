import VikunjaCore

/// v2 implementation of `LabelRepositoryProtocol`. Reuses v1's `LabelDTO` /
/// `TaskLabelDTO` / `LabelMapper` rather than adding a `LabelDTOV2` —
/// verified against a real instance's `/api/v2/openapi.json`: v2's `Label`
/// schema adds `created`, `created_by`, `description`, `updated` (this app
/// doesn't model those) but `id`, `title`, `hex_color` have the same name
/// and type in both versions, and `LabelTask`'s `label_id` matches
/// `TaskLabelDTO` exactly.
public final class VikunjaLabelRepositoryV2: LabelRepositoryProtocol {
    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func fetchLabels() async throws -> [Label] {
        let dtos: [LabelDTO] = try await client.sendAllPagesV2 {
            VikunjaEndpoints.labelsV2(page: $0)
        }
        return dtos.map(LabelMapper.toDomain)
    }

    public func create(_ label: Label) async throws -> Label {
        let endpoint = try VikunjaEndpoints.createLabelV2(dto: LabelMapper.toDTO(label))
        let dto: LabelDTO = try await client.send(endpoint)
        return LabelMapper.toDomain(dto)
    }

    public func update(_ label: Label) async throws -> Label {
        guard let id = label.id.remoteValue else {
            preconditionFailure("VikunjaLabelRepositoryV2.update: label must be synced before it can be updated")
        }
        let endpoint = try VikunjaEndpoints.updateLabelV2(id: id, dto: LabelMapper.toDTO(label))
        let dto: LabelDTO = try await client.send(endpoint)
        return LabelMapper.toDomain(dto)
    }

    public func delete(id: EntityID) async throws {
        guard let id = id.remoteValue else {
            preconditionFailure("VikunjaLabelRepositoryV2.delete: label must be synced before it can be deleted")
        }
        try await client.send(VikunjaEndpoints.deleteLabelV2(id: id))
    }

    public func addLabel(_ labelID: EntityID, toTask taskID: EntityID) async throws {
        guard let labelID = labelID.remoteValue, let taskID = taskID.remoteValue else {
            preconditionFailure("VikunjaLabelRepositoryV2.addLabel: both the label and task must be synced first")
        }
        let endpoint = try VikunjaEndpoints.addLabelToTaskV2(taskID: taskID, labelID: labelID)
        try await client.send(endpoint)
    }

    public func removeLabel(_ labelID: EntityID, fromTask taskID: EntityID) async throws {
        guard let labelID = labelID.remoteValue, let taskID = taskID.remoteValue else {
            preconditionFailure("VikunjaLabelRepositoryV2.removeLabel: both the label and task must be synced first")
        }
        try await client.removeLabel(
            labelID, with: VikunjaEndpoints.removeLabelFromTaskV2(taskID: taskID, labelID: labelID),
            checking: VikunjaEndpoints.taskV2(id: taskID),
        )
    }
}

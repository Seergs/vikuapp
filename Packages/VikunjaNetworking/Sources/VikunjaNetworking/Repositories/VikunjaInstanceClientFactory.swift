import Foundation
import VikunjaCore

/// Builds a `CapabilityProvider` for an instance URL the user just typed in —
/// used by the onboarding flow to validate a connection (`GET /api/v1/info`)
/// before an `InstanceAccount` exists for the composition root to wire a
/// long-lived client through.
public struct VikunjaInstanceClientFactory: InstanceClientFactoryProtocol {
    public init() {}

    public func makeCapabilityProvider(baseURL: URL) -> CapabilityProvider {
        VikunjaCapabilityProvider(client: URLSessionAPIClient(baseURL: baseURL))
    }

    public func makeCapabilityProvider(baseURL: URL, versionMemory: ServerVersionMemory) -> CapabilityProvider {
        VikunjaCapabilityProvider(client: URLSessionAPIClient(baseURL: baseURL), versionMemory: versionMemory)
    }

    public func makeAuthService(baseURL: URL) -> AuthServiceProtocol {
        let client = URLSessionAPIClient(baseURL: baseURL)
        return VikunjaAuthServiceSwitch(
            v1: VikunjaAuthService(client: client, baseURL: baseURL),
            v2: VikunjaAuthServiceV2(client: client, baseURL: baseURL),
            capabilityProvider: VikunjaCapabilityProvider(client: client),
        )
    }

    public func makeProjectRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> ProjectRepositoryProtocol {
        let client = URLSessionAPIClient(baseURL: baseURL, authTokenProvider: tokenProvider)
        return VikunjaProjectRepositorySwitch(
            v1: VikunjaProjectRepository(client: client),
            v2: VikunjaProjectRepositoryV2(client: client),
            capabilityProvider: VikunjaCapabilityProvider(client: client),
        )
    }

    public func makeTaskRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> TaskRepositoryProtocol {
        let client = URLSessionAPIClient(baseURL: baseURL, authTokenProvider: tokenProvider)
        return VikunjaTaskRepositorySwitch(
            v1: VikunjaTaskRepository(client: client),
            v2: VikunjaTaskRepositoryV2(client: client),
            capabilityProvider: VikunjaCapabilityProvider(client: client),
        )
    }

    public func makeTaskBulkUpdateRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> TaskBulkUpdateRepositoryProtocol {
        let client = URLSessionAPIClient(baseURL: baseURL, authTokenProvider: tokenProvider)
        return VikunjaTaskBulkUpdateRepository(
            client: client, capabilityProvider: VikunjaCapabilityProvider(client: client),
        )
    }

    public func makeLabelRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> LabelRepositoryProtocol {
        let client = URLSessionAPIClient(baseURL: baseURL, authTokenProvider: tokenProvider)
        return VikunjaLabelRepositorySwitch(
            v1: VikunjaLabelRepository(client: client),
            v2: VikunjaLabelRepositoryV2(client: client),
            capabilityProvider: VikunjaCapabilityProvider(client: client),
        )
    }

    public func makeTaskRelationRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> TaskRelationRepositoryProtocol {
        let client = URLSessionAPIClient(baseURL: baseURL, authTokenProvider: tokenProvider)
        return VikunjaTaskRelationRepositorySwitch(
            v1: VikunjaTaskRelationRepository(client: client),
            v2: VikunjaTaskRelationRepositoryV2(client: client),
            capabilityProvider: VikunjaCapabilityProvider(client: client),
        )
    }

    public func makeTaskCommentRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> TaskCommentRepositoryProtocol {
        let client = URLSessionAPIClient(baseURL: baseURL, authTokenProvider: tokenProvider)
        return VikunjaTaskCommentRepositorySwitch(
            v1: VikunjaTaskCommentRepository(client: client),
            v2: VikunjaTaskCommentRepositoryV2(client: client),
            capabilityProvider: VikunjaCapabilityProvider(client: client),
        )
    }

    public func makeUserRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> UserRepositoryProtocol {
        let client = URLSessionAPIClient(baseURL: baseURL, authTokenProvider: tokenProvider)
        return VikunjaUserRepositorySwitch(
            v1: VikunjaUserRepository(client: client),
            v2: VikunjaUserRepositoryV2(client: client),
            capabilityProvider: VikunjaCapabilityProvider(client: client),
        )
    }

    public func makeUserAvatarRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> UserAvatarRepositoryProtocol? {
        let client = URLSessionAPIClient(baseURL: baseURL, authTokenProvider: tokenProvider)
        return VikunjaUserAvatarRepository(
            client: client, capabilityProvider: VikunjaCapabilityProvider(client: client),
        )
    }

    public func makeTaskAttachmentRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> TaskAttachmentRepositoryProtocol {
        let client = URLSessionAPIClient(baseURL: baseURL, authTokenProvider: tokenProvider)
        return VikunjaTaskAttachmentRepositorySwitch(
            v1: VikunjaTaskAttachmentRepository(client: client),
            v2: VikunjaTaskAttachmentRepositoryV2(client: client),
            capabilityProvider: VikunjaCapabilityProvider(client: client),
        )
    }

    /// No v1/v2 switch: Kanban is net-new and goes straight to v2. Callers
    /// must check `CapabilityProvider.supports(.apiV2)` themselves before
    /// using the result on a pre-2.4 server.
    public func makeBucketRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> BucketRepositoryProtocol {
        VikunjaBucketRepository(client: URLSessionAPIClient(baseURL: baseURL, authTokenProvider: tokenProvider))
    }

    public func makeWebhookRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> WebhookRepositoryProtocol {
        let client = URLSessionAPIClient(baseURL: baseURL, authTokenProvider: tokenProvider)
        return VikunjaWebhookRepositorySwitch(
            v1: VikunjaWebhookRepository(client: client),
            v2: VikunjaWebhookRepositoryV2(client: client),
            capabilityProvider: VikunjaCapabilityProvider(client: client),
        )
    }

    public func makeFilterRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> FilterRepositoryProtocol {
        let client = URLSessionAPIClient(baseURL: baseURL, authTokenProvider: tokenProvider)
        return VikunjaFilterRepositorySwitch(
            v1: VikunjaFilterRepository(client: client),
            v2: VikunjaFilterRepositoryV2(client: client),
            capabilityProvider: VikunjaCapabilityProvider(client: client),
        )
    }

    /// No v1/v2 switch: the trash only exists in v2.
    public func makeTrashRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> TrashRepositoryProtocol? {
        VikunjaTrashRepository(client: URLSessionAPIClient(baseURL: baseURL, authTokenProvider: tokenProvider))
    }
}

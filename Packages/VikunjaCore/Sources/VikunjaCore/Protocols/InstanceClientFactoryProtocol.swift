import Foundation

/// Builds clients for a given instance URL. Used both by the onboarding flow,
/// to test a connection (`GET /api/v1/info`) before an `InstanceAccount`
/// exists, and by the composition root, to wire an authenticated repository
/// through for an already-connected account.
public protocol InstanceClientFactoryProtocol: Sendable {
    func makeCapabilityProvider(baseURL: URL) -> CapabilityProvider

    /// - Parameter versionMemory: where the server's version is remembered, so
    ///   `.trash` can still be answered offline.
    func makeCapabilityProvider(baseURL: URL, versionMemory: ServerVersionMemory) -> CapabilityProvider

    /// Builds a service for logging in against `baseURL` — no `tokenProvider`,
    /// since login itself is what produces the credential.
    func makeAuthService(baseURL: URL) -> AuthServiceProtocol

    /// - Parameter tokenProvider: resolves the account's bearer token per
    ///   request, so the repository never caches a token that's since been
    ///   rotated or removed.
    func makeProjectRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> ProjectRepositoryProtocol

    func makeTaskRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> TaskRepositoryProtocol

    func makeTaskBulkUpdateRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> TaskBulkUpdateRepositoryProtocol

    func makeLabelRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> LabelRepositoryProtocol

    func makeTaskRelationRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> TaskRelationRepositoryProtocol

    func makeTaskCommentRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> TaskCommentRepositoryProtocol

    func makeTaskAttachmentRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> TaskAttachmentRepositoryProtocol

    func makeUserRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> UserRepositoryProtocol

    func makeUserAvatarRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> UserAvatarRepositoryProtocol?

    func makeBucketRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> BucketRepositoryProtocol

    func makeWebhookRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> WebhookRepositoryProtocol

    func makeFilterRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> FilterRepositoryProtocol

    func makeTrashRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> TrashRepositoryProtocol?
}

public extension InstanceClientFactoryProtocol {
    func makeCapabilityProvider(baseURL: URL, versionMemory _: ServerVersionMemory) -> CapabilityProvider {
        makeCapabilityProvider(baseURL: baseURL)
    }

    func makeTrashRepository(
        baseURL _: URL,
        tokenProvider _: @escaping @Sendable () async throws -> String?,
    ) -> TrashRepositoryProtocol? {
        nil
    }

    func makeUserAvatarRepository(
        baseURL _: URL,
        tokenProvider _: @escaping @Sendable () async throws -> String?,
    ) -> UserAvatarRepositoryProtocol? {
        nil
    }
}

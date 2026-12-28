#if DEBUG
import Foundation
import VikunjaCore

/// Explicit @concurrent token closure types match Core's protocol across the
/// app target's NonisolatedNonsendingByDefault compilation setting.
nonisolated struct UITestClientFactory: InstanceClientFactoryProtocol {
    struct Instance: Sendable {
        let url: URL
        let tasks: UITestTaskRepository
        let projects: UITestProjectRepository
        let auxiliary: UITestAuxiliaryRepository
        let capabilities: UITestCapabilityProvider
    }

    private let instanceURLs: [URL]
    private let instances: [URL: Instance]
    private let unsupportedAuth = UITestAuxiliaryRepository()

    init(
        directory: URL, scenario: UITestScenario, resetsState: Bool, conditions: UITestServerConditions,
    ) throws {
        self.instanceURLs = scenario.instances.map(\.baseURL)
        self.instances = try Dictionary(uniqueKeysWithValues: scenario.instances.enumerated().map { index, account in
            let path = directory.appendingPathComponent("instance-\(index)", isDirectory: true)
            if resetsState {
                try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            }
            let tasks = try UITestTaskRepository(
                directory: path, seed: resetsState ? scenario : nil, secondInstance: index == 1,
                conditions: conditions, baseURL: account.baseURL,
            )
            return try (account.baseURL, Instance(
                url: account.baseURL,
                tasks: tasks,
                projects: UITestProjectRepository(
                    directory: path, seed: resetsState, secondInstance: index == 1,
                    includesFavorites: scenario == .todayFavorites,
                    conditions: conditions, baseURL: account.baseURL,
                ),
                auxiliary: UITestAuxiliaryRepository(tasks: tasks, allowsFixtureSignIn: true),
                capabilities: UITestCapabilityProvider(
                    version: scenario.version,
                    supportsAPIV2: scenario != .capabilityLimited,
                    localAuthEnabled: scenario != .oidcOnly,
                    supportsOAuth: scenario == .oauthServer,
                    conditions: conditions,
                    baseURL: account.baseURL,
                ),
            ))
        })
    }

    func instance(at index: Int) -> Instance? {
        guard instanceURLs.indices.contains(index) else { return nil }
        return instances[instanceURLs[index]]
    }

    private func instance(for url: URL) -> Instance {
        guard let instance = instances[url] else { fatalError("No repository fixture for this UI test instance") }
        return instance
    }

    func makeCapabilityProvider(baseURL: URL) -> CapabilityProvider {
        instances[baseURL]?.capabilities ?? UITestCapabilityProvider(version: nil, supportsAPIV2: false)
    }

    func makeAuthService(baseURL: URL) -> AuthServiceProtocol {
        instances[baseURL]?.auxiliary ?? unsupportedAuth
    }

    func makeProjectRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable @concurrent () async throws -> String?,
    ) -> ProjectRepositoryProtocol {
        instance(for: baseURL).projects
    }

    func makeTaskRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable @concurrent () async throws -> String?,
    ) -> TaskRepositoryProtocol {
        instance(for: baseURL).tasks
    }

    func makeTaskBulkUpdateRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable @concurrent () async throws -> String?,
    ) -> TaskBulkUpdateRepositoryProtocol {
        instance(for: baseURL).tasks
    }

    func makeLabelRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable @concurrent () async throws -> String?,
    ) -> LabelRepositoryProtocol {
        instance(for: baseURL).auxiliary
    }

    func makeTaskRelationRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable @concurrent () async throws -> String?,
    ) -> TaskRelationRepositoryProtocol {
        instance(for: baseURL).auxiliary
    }

    func makeTaskCommentRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable @concurrent () async throws -> String?,
    ) -> TaskCommentRepositoryProtocol {
        instance(for: baseURL).auxiliary
    }

    func makeTaskAttachmentRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable @concurrent () async throws -> String?,
    ) -> TaskAttachmentRepositoryProtocol {
        instance(for: baseURL).auxiliary
    }

    func makeUserRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable @concurrent () async throws -> String?,
    ) -> UserRepositoryProtocol {
        instance(for: baseURL).auxiliary
    }

    func makeBucketRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable @concurrent () async throws -> String?,
    ) -> BucketRepositoryProtocol {
        instance(for: baseURL).auxiliary
    }

    func makeWebhookRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable @concurrent () async throws -> String?,
    ) -> WebhookRepositoryProtocol {
        instance(for: baseURL).auxiliary
    }

    func makeFilterRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable @concurrent () async throws -> String?,
    ) -> FilterRepositoryProtocol {
        instance(for: baseURL).auxiliary
    }
}

nonisolated struct UITestCapabilityProvider: CapabilityProvider {
    let version: String?
    let supportsAPIV2: Bool
    var localAuthEnabled = true
    var supportsOAuth = false
    var conditions: UITestServerConditions?
    var baseURL: URL?

    func serverInfo() async throws -> VikunjaServerInfo {
        guard let version else { throw UITestFixtureError.unsupported("Probing an unknown instance") }
        if let conditions, let baseURL {
            try await conditions.beforeRequest(.serverInfo, at: baseURL)
        }
        guard let authURL = URL(string: "https://auth.ui-testing.invalid/authorize") else {
            throw UITestFixtureError.unsupported("Invalid OIDC fixture")
        }
        let provider = OIDCProvider(key: "test", name: "Test SSO", authURL: authURL, clientID: "test", scope: "openid")
        return VikunjaServerInfo(
            version: version, caldavEnabled: false, totpEnabled: true, registrationEnabled: false,
            localAuthEnabled: localAuthEnabled, oidcProviders: [provider],
        )
    }

    func supports(_ feature: VikunjaFeature) async -> Bool {
        (supportsAPIV2 && feature == .apiV2) || (supportsOAuth && feature == .oauthServer)
    }
}
#endif

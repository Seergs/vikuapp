import Foundation
@testable import Onboarding
import VikunjaCore

final class FakeAccountStore: AccountStoreProtocol, @unchecked Sendable {
    private(set) var accounts: [InstanceAccount] = []
    private(set) var tokens: [InstanceAccount.ID: String] = [:]
    private var activeID: InstanceAccount.ID?
    var addAccountCallCount = 0

    func fetchAccounts() async throws -> [InstanceAccount] {
        accounts
    }

    func activeAccount() async throws -> InstanceAccount? {
        accounts.first { $0.id == activeID }
    }

    func addAccount(_ account: InstanceAccount, token: String) async throws {
        addAccountCallCount += 1
        accounts.removeAll { $0.id == account.id }
        accounts.append(account)
        tokens[account.id] = token
        activeID = account.id
    }

    func updateAccount(_ account: InstanceAccount, token: String?) async throws {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else {
            throw VikunjaError.notFound
        }
        accounts[index] = account
        if let token {
            tokens[account.id] = token
        }
    }

    func replaceSession(
        _ account: InstanceAccount, token: String, expected: InstanceAccount, matchingToken: String?,
    ) async throws {
        guard try await fetchAccounts().contains(expected),
              try await self.token(forAccountID: expected.id) == matchingToken else {
            throw ConnectionIdentityError.sessionChanged
        }
        try expected.validateIdentity(of: account)
        try await updateAccount(account, token: token)
    }

    func updateSession(
        for account: InstanceAccount, matchingToken: String, token: String?, needsReauthentication: Bool,
    ) throws -> Bool {
        guard let index = accounts.firstIndex(where: { $0 == account }),
              tokens[account.id] == matchingToken else { return false }
        accounts[index].needsReauthentication = needsReauthentication
        if let token {
            tokens[account.id] = token
        }
        return true
    }

    func removeAccount(id: InstanceAccount.ID) async throws {
        accounts.removeAll { $0.id == id }
        tokens[id] = nil
    }

    func setActiveAccount(id: InstanceAccount.ID) async throws {
        activeID = id
    }

    func token(forAccountID id: InstanceAccount.ID) async throws -> String? {
        tokens[id]
    }
}

struct FakeCapabilityProvider: CapabilityProvider {
    var result: Result<VikunjaServerInfo, VikunjaError>
    var supportsLocalAuth = false
    var supportsOAuth = false
    var responseDelay: Duration = .zero

    func serverInfo() async throws -> VikunjaServerInfo {
        if responseDelay > .zero {
            try await Task.sleep(for: responseDelay)
        }
        return try result.get()
    }

    func supports(_ feature: VikunjaFeature) async -> Bool {
        switch feature {
        case .localAuth:
            supportsLocalAuth
        case .oauthServer:
            supportsOAuth
        default:
            false
        }
    }
}

final class FakeAuthService: AuthServiceProtocol, @unchecked Sendable {
    var loginResult: Result<AuthSession, VikunjaError> = .failure(.network("not configured"))
    var apiTokenError: VikunjaError?
    private(set) var loginCredentials: [LoginCredentials] = []

    func login(_ credentials: LoginCredentials) async throws -> AuthSession {
        loginCredentials.append(credentials)
        return try loginResult.get()
    }

    func loginWithAPIToken(_ token: String) async throws -> AuthSession {
        if let apiTokenError {
            throw apiTokenError
        }
        return AuthSession(token: token, user: User(id: 1, username: "sergio"))
    }

    func loginWithOIDC(provider _: OIDCProvider, code _: String, redirectURI _: URL) async throws -> AuthSession {
        try loginResult.get()
    }

    func makeOAuthAuthorizationRequest(
        frontendURL: URL,
        clientID: String,
        redirectURI: URL,
    ) throws -> OAuthAuthorizationRequest {
        OAuthAuthorizationRequest(
            authorizationURL: frontendURL, clientID: clientID, redirectURI: redirectURI,
            state: "state", codeVerifier: "verifier",
        )
    }

    var oauthResult: Result<AuthSession, VikunjaError> = .failure(.unauthorized)

    func loginWithOAuth(code _: String, request _: OAuthAuthorizationRequest) async throws -> AuthSession {
        try oauthResult.get()
    }

    func logout(accessToken _: String) async throws {}
}

final class FakeOIDCAuthenticating: OIDCAuthenticating, @unchecked Sendable {
    var result: Result<String, Error> = .failure(VikunjaError.network("not configured"))
    private(set) var requestedProviders: [OIDCProvider] = []
    private(set) var requestedRedirectURIs: [URL] = []

    func authenticate(provider: OIDCProvider, redirectURI: URL) async throws -> String {
        requestedProviders.append(provider)
        requestedRedirectURIs.append(redirectURI)
        return try result.get()
    }
}

/// Answers every sign-in page with a callback carrying a code and the
/// `FakeAuthService` request's state.
final class FakeOAuthAuthorizer: OAuthAuthorizing, @unchecked Sendable {
    func authorize(url _: URL, callbackScheme: String) async throws -> URL {
        guard let callback = URL(string: "\(callbackScheme)://oauth-callback?code=the-code&state=state") else {
            throw OAuthAuthError.missingAuthorizationCode
        }
        return callback
    }

    func cancel() {}
}

final class FakeInstanceClientFactory: InstanceClientFactoryProtocol, @unchecked Sendable {
    var result: Result<VikunjaServerInfo, VikunjaError> = .success(
        VikunjaServerInfo(version: "0.24.6", caldavEnabled: false, totpEnabled: false, registrationEnabled: false),
    )
    var supportsLocalAuth = false
    var supportsOAuth = false
    var responseDelay: Duration = .zero
    let authService = FakeAuthService()
    private(set) var requestedBaseURLs: [URL] = []

    func makeCapabilityProvider(baseURL: URL) -> CapabilityProvider {
        requestedBaseURLs.append(baseURL)
        return FakeCapabilityProvider(
            result: result,
            supportsLocalAuth: supportsLocalAuth,
            supportsOAuth: supportsOAuth,
            responseDelay: responseDelay,
        )
    }

    func makeAuthService(baseURL _: URL) -> AuthServiceProtocol {
        authService
    }

    func makeProjectRepository(
        baseURL _: URL,
        tokenProvider _: @escaping @Sendable () async throws -> String?,
    ) -> ProjectRepositoryProtocol {
        fatalError("not exercised by Onboarding tests")
    }

    func makeTaskRepository(
        baseURL _: URL,
        tokenProvider _: @escaping @Sendable () async throws -> String?,
    ) -> TaskRepositoryProtocol {
        fatalError("not exercised by Onboarding tests")
    }

    func makeTaskBulkUpdateRepository(
        baseURL: URL,
        tokenProvider: @escaping @Sendable () async throws -> String?,
    ) -> TaskBulkUpdateRepositoryProtocol {
        fatalError("Bulk completion is not exercised by these tests")
    }

    func makeLabelRepository(
        baseURL _: URL,
        tokenProvider _: @escaping @Sendable () async throws -> String?,
    ) -> LabelRepositoryProtocol {
        fatalError("not exercised by Onboarding tests")
    }

    func makeTaskRelationRepository(
        baseURL _: URL,
        tokenProvider _: @escaping @Sendable () async throws -> String?,
    ) -> TaskRelationRepositoryProtocol {
        fatalError("not exercised by Onboarding tests")
    }

    func makeTaskCommentRepository(
        baseURL _: URL,
        tokenProvider _: @escaping @Sendable () async throws -> String?,
    ) -> TaskCommentRepositoryProtocol {
        fatalError("not exercised by Onboarding tests")
    }

    func makeTaskAttachmentRepository(
        baseURL _: URL,
        tokenProvider _: @escaping @Sendable () async throws -> String?,
    ) -> TaskAttachmentRepositoryProtocol {
        fatalError("not exercised by Onboarding tests")
    }

    func makeUserRepository(
        baseURL _: URL,
        tokenProvider _: @escaping @Sendable () async throws -> String?,
    ) -> UserRepositoryProtocol {
        fatalError("not exercised by Onboarding tests")
    }

    func makeBucketRepository(
        baseURL _: URL,
        tokenProvider _: @escaping @Sendable () async throws -> String?,
    ) -> BucketRepositoryProtocol {
        fatalError("not exercised by Onboarding tests")
    }

    func makeWebhookRepository(
        baseURL _: URL,
        tokenProvider _: @escaping @Sendable () async throws -> String?,
    ) -> WebhookRepositoryProtocol {
        fatalError("not exercised by Onboarding tests")
    }

    func makeFilterRepository(
        baseURL _: URL,
        tokenProvider _: @escaping @Sendable () async throws -> String?,
    ) -> FilterRepositoryProtocol {
        fatalError("not exercised by Onboarding tests")
    }
}

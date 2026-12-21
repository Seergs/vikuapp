import Foundation
import VikunjaCore

/// Redeems an OAuth authorization code through `endpoint` and turns the
/// result into the same opaque `AuthSession` a password or OIDC login
/// produces, so `PasswordSessionRefresher` renews it like any other session
/// (the server's refresh endpoints accept an OAuth refresh token too).
enum OAuthSessionExchange {
    static func login(client: APIClient, endpoint: Endpoint, v2: Bool) async throws -> AuthSession {
        let dto: OAuthTokenResponseDTO = try await client.send(endpoint)
        let credential = PasswordSessionCredential(accessToken: dto.accessToken, refreshToken: dto.refreshToken)
        let token = try credential.encodedForStorage()
        let user = try await AuthenticatedUserReader.fetch(client: client, token: dto.accessToken, v2: v2)
        return AuthSession(token: token, user: user)
    }
}

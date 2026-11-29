import Foundation
import VikunjaCore

struct VikunjaUserAvatarRepository: UserAvatarRepositoryProtocol {
    let client: APIClient
    let capabilityProvider: CapabilityProvider

    func fetchAvatar(username: String) async throws -> Data? {
        guard !username.isEmpty, !username.contains("/"), username != ".", username != ".." else {
            throw VikunjaError.notFound
        }

        let v2 = await capabilityProvider.supports(.apiV2)
        let basePath = v2 ? "/api/v2" : "/api/v1"
        let settingsPath = v2 ? "/user/settings/avatar/provider" : "/user/settings/avatar"
        let settings: AvatarSettingsDTO = try await client.send(Endpoint(path: basePath + settingsPath))
        switch settings.avatarProvider {
        case "upload", "openid", "ldap":
            try Task.checkCancellation()
            return try await client.data(Endpoint(
                path: "\(basePath)/avatar/\(username)",
                queryItems: [URLQueryItem(name: "size", value: "128")],
            ))
        default:
            return nil
        }
    }
}

private struct AvatarSettingsDTO: Decodable, Sendable {
    let avatarProvider: String

    enum CodingKeys: String, CodingKey {
        case avatarProvider = "avatar_provider"
    }
}

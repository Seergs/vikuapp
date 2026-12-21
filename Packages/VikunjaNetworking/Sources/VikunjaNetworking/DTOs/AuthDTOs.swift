import Foundation
import VikunjaCore

struct LoginRequestDTO: Encodable {
    let username: String
    let password: String
    let totpPasscode: String?
    let longToken: Bool

    enum CodingKeys: String, CodingKey {
        case username
        case password
        case totpPasscode = "totp_passcode"
        case longToken = "long_token"
    }
}

struct AuthTokenDTO: Decodable {
    let token: String
}

/// Body of `POST /api/v1/auth/openid/{provider}/callback`, mirroring
/// Vikunja's Go `openid.Callback` struct.
struct OIDCCallbackRequestDTO: Encodable {
    let code: String
    let scope: String
    let redirectURL: String

    enum CodingKeys: String, CodingKey {
        case code
        case scope
        case redirectURL = "redirect_url"
    }
}

/// Body of `POST /api/v1/oauth/token` (and v2's) for the
/// `authorization_code` grant, mirroring Vikunja's Go
/// `oauth2server.TokenRequest`. Sent as JSON: v1 rejects form encoding.
struct OAuthTokenRequestDTO: Encodable {
    let grantType: String
    let code: String
    let clientID: String
    let redirectURI: String
    let codeVerifier: String

    enum CodingKeys: String, CodingKey {
        case grantType = "grant_type"
        case code
        case clientID = "client_id"
        case redirectURI = "redirect_uri"
        case codeVerifier = "code_verifier"
    }
}

/// Mirror of Vikunja's Go `oauth2server.TokenResponse`. Unlike the password
/// and OIDC logins, the refresh token arrives in the body, not a cookie.
struct OAuthTokenResponseDTO: Decodable {
    let accessToken: String
    let tokenType: String
    let expiresIn: Int
    let refreshToken: String

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case tokenType = "token_type"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
    }
}

/// What's actually persisted in the Keychain (via `AccountStoreProtocol`'s
/// opaque token slot) for a password-based *or* OIDC-based account — the
/// current access token plus, on a v2.0+ server, the refresh token needed to
/// renew it. `nil` `refreshToken` signals a pre-2.0 server, where the access
/// token itself is renewed via `VikunjaEndpoints.userTokenRenew()` instead.
struct PasswordSessionCredential: Codable {
    let accessToken: String
    let refreshToken: String?

    /// The JSON string stored in the Keychain's opaque token slot.
    func encodedForStorage() throws -> String {
        try String(bytes: JSONEncoder().encode(self), encoding: .utf8) ?? ""
    }
}

extension OAuthTokenRequestDTO {
    init(code: String, request: OAuthAuthorizationRequest) {
        self.init(
            grantType: "authorization_code",
            code: code,
            clientID: request.clientID,
            redirectURI: request.redirectURI.absoluteString,
            codeVerifier: request.codeVerifier,
        )
    }
}

import Foundation
import Testing
import VikunjaCore
@testable import VikunjaNetworking

struct OAuthTests {
    private static let redirectURI = URL(string: "vikunja-viku://oauth-callback")!

    @Test
    func `code challenge is the unpadded base64url SHA-256 of the verifier`() {
        // Reference value computed independently with Python's hashlib and
        // base64.urlsafe_b64encode, then accepted by a real Vikunja 2.3.0.
        let verifier = "dBjftJeZ4CVP-mJ92IFXqxRsKSEa8z_C5fW-2IHyIPw"

        #expect(OAuthPKCE.codeChallenge(for: verifier) == "bxM7O4cyVS9uRASkR97LFBBCZ54t0u2sEr5Jzfh9rFQ")
    }

    @Test
    func `code verifiers meet the PKCE length and alphabet and never repeat`() {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let verifiers = (0 ..< 20).map { _ in OAuthPKCE.makeCodeVerifier() }

        for verifier in verifiers {
            #expect((43 ... 128).contains(verifier.count))
            #expect(verifier.unicodeScalars.allSatisfy { allowed.contains($0) })
        }
        #expect(Set(verifiers).count == verifiers.count)
    }

    @Test
    func `authorization url targets the frontend page with every PKCE parameter`() throws {
        let frontend = try #require(URL(string: "https://tasks.example.com/"))

        let request = try OAuthAuthorizationRequestBuilder.make(
            frontendURL: frontend, clientID: "viku-ios", redirectURI: Self.redirectURI,
        )

        let components = try #require(URLComponents(url: request.authorizationURL, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(components.scheme == "https")
        #expect(components.host == "tasks.example.com")
        #expect(components.path == "/oauth/authorize")
        #expect(query["response_type"] == "code")
        #expect(query["client_id"] == "viku-ios")
        #expect(query["redirect_uri"] == "vikunja-viku://oauth-callback")
        #expect(query["code_challenge"] == OAuthPKCE.codeChallenge(for: request.codeVerifier))
        #expect(query["code_challenge_method"] == "S256")
        #expect(query["state"] == request.state)
        #expect(!request.state.isEmpty)
        #expect(request.clientID == "viku-ios")
        #expect(request.redirectURI == Self.redirectURI)
    }

    @Test(arguments: [
        ("https://example.com/vikunja/", "/vikunja/oauth/authorize"),
        ("https://example.com/vikunja", "/vikunja/oauth/authorize"),
        ("https://example.com", "/oauth/authorize"),
    ])
    func `authorization url keeps a frontend served under a sub path`(frontend: String, expectedPath: String) throws {
        let url = try OAuthAuthorizationRequestBuilder.authorizationURL(
            frontendURL: #require(URL(string: frontend)),
            clientID: "viku-ios",
            redirectURI: Self.redirectURI,
            codeChallenge: "challenge",
            state: "state",
        )

        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.path == expectedPath)
    }

    @Test
    func `authorization url drops a query or fragment configured on the frontend`() throws {
        let url = try OAuthAuthorizationRequestBuilder.authorizationURL(
            frontendURL: #require(URL(string: "https://example.com/?lang=es#/home")),
            clientID: "viku-ios",
            redirectURI: Self.redirectURI,
            codeChallenge: "challenge",
            state: "state",
        )

        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.fragment == nil)
        #expect(components.queryItems?.contains { $0.name == "lang" } == false)
    }

    @Test
    func `token request encodes the authorization code grant in snake case`() throws {
        let request = try OAuthAuthorizationRequest(
            authorizationURL: #require(URL(string: "https://example.com/oauth/authorize")),
            clientID: "viku-ios",
            redirectURI: Self.redirectURI,
            state: "state",
            codeVerifier: "verifier",
        )

        let json = try #require(
            JSONSerialization.jsonObject(
                with: JSONEncoder().encode(OAuthTokenRequestDTO(code: "auth-code", request: request)),
            ) as? [String: Any],
        )

        #expect(json["grant_type"] as? String == "authorization_code")
        #expect(json["code"] as? String == "auth-code")
        #expect(json["client_id"] as? String == "viku-ios")
        #expect(json["redirect_uri"] as? String == "vikunja-viku://oauth-callback")
        #expect(json["code_verifier"] as? String == "verifier")
    }

    @Test(arguments: ["oauth-token", "oauth-token-v2"])
    func `decodes the token response a real server returns`(fixture: String) throws {
        let url = try #require(Bundle.module.url(forResource: fixture, withExtension: "json"))

        let dto = try JSONDecoder().decode(OAuthTokenResponseDTO.self, from: Data(contentsOf: url))

        #expect(dto.tokenType == "bearer")
        #expect(dto.expiresIn == 600)
        #expect(dto.accessToken.split(separator: ".").count == 3)
        #expect(!dto.refreshToken.isEmpty)
    }
}

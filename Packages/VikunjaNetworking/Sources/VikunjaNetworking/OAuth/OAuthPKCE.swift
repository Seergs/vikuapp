import CryptoKit
import Foundation
import Security

/// PKCE (RFC 7636) and `state` values for an OAuth authorization request.
/// Vikunja's authorization server only accepts the `S256` method.
enum OAuthPKCE {
    static let challengeMethod = "S256"

    /// 32 random bytes, base64url-encoded: 43 characters, inside RFC 7636's
    /// 43...128 range and its unreserved-character alphabet.
    static func makeCodeVerifier() -> String {
        base64URL(randomBytes(count: 32))
    }

    /// Opaque, unguessable value echoed back on the callback.
    static func makeState() -> String {
        base64URL(randomBytes(count: 16))
    }

    /// `BASE64URL(SHA256(ASCII(code_verifier)))`, without padding.
    static func codeChallenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        if status != errSecSuccess {
            // The system CSPRNG doesn't fail in practice; fall back to
            // Swift's own CSPRNG-backed generator rather than weak bytes.
            var generator = SystemRandomNumberGenerator()
            bytes = (0 ..< count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        }
        return Data(bytes)
    }
}

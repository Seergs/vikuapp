import Foundation

public protocol UserAvatarRepositoryProtocol: Sendable {
    /// Returns nil when the configured provider does not supply a personal image.
    /// Request failures throw so callers can keep their last cached image.
    func fetchAvatar(username: String) async throws -> Data?
}

/// Local image storage scoped to one connection.
public protocol AccountAvatarCaching: Sendable {
    func cachedAvatar() async -> Data?
    func setCachedAvatar(_ data: Data?) async
}

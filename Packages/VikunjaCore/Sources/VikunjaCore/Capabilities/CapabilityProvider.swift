public protocol CapabilityProvider: Sendable {
    func serverInfo() async throws -> VikunjaServerInfo

    /// Fetches server information for a one-off probe controlled by the caller.
    func probeServerInfo() async throws -> VikunjaServerInfo
    func supports(_ feature: VikunjaFeature) async -> Bool

    /// Whether a server that reported `info` supports `feature`. Answers for
    /// information the caller already probed, without another request.
    func supports(_ feature: VikunjaFeature, in info: VikunjaServerInfo) async -> Bool
}

public extension CapabilityProvider {
    func probeServerInfo() async throws -> VikunjaServerInfo {
        try await serverInfo()
    }

    func supports(_ feature: VikunjaFeature, in _: VikunjaServerInfo) async -> Bool {
        await supports(feature)
    }
}

/// A `CapabilityProvider` that reports no feature as supported. The default
/// for previews and for any view model collaborator that doesn't gate on a
/// real server's capabilities in its tests, mirroring `NoopToastPresenter`/
/// `NoopHapticFeedback` — fails closed (a feature stays hidden) rather than
/// crashing when nothing more specific is wired in.
public struct NoopCapabilityProvider: CapabilityProvider {
    public init() {}

    public func serverInfo() async throws -> VikunjaServerInfo {
        throw VikunjaError.notFound
    }

    public func supports(_: VikunjaFeature) async -> Bool {
        false
    }
}

import VikunjaCore

/// Hits `/api/v1/info` once and caches the result in memory for the session.
/// Features query `supports(_:)` instead of comparing versions by hand.
public actor VikunjaCapabilityProvider: CapabilityProvider {
    private static let minimumAPIV2Version = ServerVersion(major: 2, minor: 4, patch: 0)
    private static let minimumOAuthServerVersion = ServerVersion(major: 2, minor: 3, patch: 0)
    private static let minimumTrashVersion = ServerVersion(major: 2, minor: 8, patch: 0)

    private let client: APIClient
    private let versionMemory: ServerVersionMemory?
    private var cachedInfo: VikunjaServerInfo?
    /// Coalesces concurrent first callers into one request. Actors are
    /// reentrant across `await`, so without this, N concurrent callers that
    /// all see `cachedInfo == nil` (e.g. `AccountTaskLoader` resolving
    /// `.apiV2` once per project, all at once via `withTaskGroup`) would
    /// each kick off their own `/api/v1/info` request instead of sharing
    /// the one already in flight (same single-flight shape as
    /// `PasswordSessionRefresher.coordinatedRefresh`).
    private var inFlight: Task<VikunjaServerInfo, Error>?

    public init(client: APIClient, versionMemory: ServerVersionMemory? = nil) {
        self.client = client
        self.versionMemory = versionMemory
    }

    public func serverInfo() async throws -> VikunjaServerInfo {
        if let cachedInfo {
            return cachedInfo
        }
        if let inFlight {
            return try await inFlight.value
        }
        let task = Task { try await fetchServerInfo() }
        inFlight = task
        defer { inFlight = nil }
        let info = try await task.value
        cachedInfo = info
        await versionMemory?.save(info.version)
        return info
    }

    /// Tries v1 first, the one endpoint guaranteed to exist on every server
    /// version this app has ever supported, including one too old for v2 at
    /// all. Falls back to v2's `/info` only on a 404 from v1's, which can
    /// only mean the server has removed `/api/v1/*` entirely (Vikunja's
    /// 4.0). v2's `/info` reports the same core fields v1's does (see
    /// `LocalAuthInfoDTO.registrationEnabled`'s doc comment for the one
    /// field that moved). Any other failure (network error, 500, ...)
    /// surfaces as-is rather than masking it behind a second,
    /// likely-also-failing request.
    private func fetchServerInfo() async throws -> VikunjaServerInfo {
        do {
            let dto: ServerInfoDTO = try await client.send(VikunjaEndpoints.info())
            return ServerInfoMapper.toDomain(dto)
        } catch VikunjaError.notFound {
            let dto: ServerInfoDTO = try await client.send(VikunjaEndpoints.infoV2())
            return ServerInfoMapper.toDomain(dto)
        }
    }

    public func supports(_ feature: VikunjaFeature) async -> Bool {
        guard let info = try? await serverInfo() else {
            return feature == .trash ? await rememberedVersionSupportsTrash() : false
        }
        switch feature {
        case .caldav:
            return info.caldavEnabled
        case .totp:
            return info.totpEnabled
        case .registration:
            return info.registrationEnabled
        case .localAuth:
            return info.localAuthEnabled
        case .openIDConnect:
            return !info.oidcProviders.isEmpty
        case .apiV2:
            guard let version = ServerVersion(info.version) else { return false }
            return version >= Self.minimumAPIV2Version
        case .oauthServer:
            guard let version = ServerVersion(info.version) else { return false }
            return version >= Self.minimumOAuthServerVersion
        case .trash:
            return Self.supportsTrash(info.version)
        }
    }

    /// Deleting works offline, so whether it can be undone has to be known
    /// offline too: the last version this account reported answers for a
    /// server that can't be reached.
    private func rememberedVersionSupportsTrash() async -> Bool {
        guard let version = await versionMemory?.load() else { return false }
        return Self.supportsTrash(version)
    }

    private static func supportsTrash(_ version: String) -> Bool {
        ServerVersion(version).map { $0 >= minimumTrashVersion } ?? false
    }
}

public enum VikunjaError: Error, Equatable, Sendable {
    case unauthorized
    case notFound
    case bucketFull
    case bucketCapacity(column: String, project: String)
    case invalidInstanceURL
    /// The user entered an `http://` instance address without opting in to an
    /// insecure connection — HTTPS is required unless the "insecure connection"
    /// toggle on the connection form is turned on.
    case insecureInstanceURL
    case server(message: String, statusCode: Int)
    case decoding(String)
    /// The device has no internet connection; cached data remains usable.
    case offline
    case network(String)
    /// A request was aborted by the transport after exceeding its timeout
    /// (`URLError.timedOut`), distinct from `.network`, which covers every
    /// other connectivity failure (no route, DNS failure, TLS error, etc.).
    case timeout
    case unsupportedServerVersion(minimumRequired: String, actual: String)
    /// A password login was rejected because the account has TOTP enabled
    /// and no (or an incorrect) passcode was supplied — the caller should
    /// prompt for one and retry.
    case totpRequired
    /// A password/OIDC session's refresh token was itself rejected by the
    /// server — the session can't be renewed, only replaced by signing in
    /// again. Distinct from `.unauthorized`, which covers a single rejected
    /// request (e.g. a revoked API token) and doesn't imply anything about
    /// whether renewal is possible. Thrown by `PasswordSessionRefresher`
    /// instead of its usual silent fall-back-to-the-stale-token behavior.
    case sessionExpired
    /// The project this item belongs to is in the server's trash, so it has to
    /// be restored first.
    case parentProjectInTrash
    /// The API token is valid but wasn't given access to this action. The
    /// server answers 401 for both, so this is only thrown after confirming
    /// that the token still works.
    case missingTokenPermission
}

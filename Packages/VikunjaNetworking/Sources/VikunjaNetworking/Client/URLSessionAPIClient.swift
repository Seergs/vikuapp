import Foundation
import os
import VikunjaCore

private let apiLogger = Logger(subsystem: "dev.sergiosuarez.vikunja", category: "networking")

/// Concrete `APIClient` implementation on top of `URLSession`. This is the only piece
/// of the project that knows Vikunja speaks HTTP/JSON — `baseURL` and the token are
/// resolved via closures so this client stays decoupled from any particular account
/// or instance.
public actor URLSessionAPIClient: APIClient {
    private let baseURL: URL
    private let session: URLSession
    private let authTokenProvider: @Sendable () async throws -> String?
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder
    private let retryPolicy: RetryPolicy
    private let delayer: RetryDelaying

    public init(
        baseURL: URL,
        session: URLSession = .vikunjaDefault,
        authTokenProvider: @escaping @Sendable () async throws -> String? = { nil },
    ) {
        self.init(
            baseURL: baseURL,
            session: session,
            authTokenProvider: authTokenProvider,
            retryPolicy: .default,
            delayer: TaskSleepDelayer(),
        )
    }

    init(
        baseURL: URL,
        session: URLSession,
        authTokenProvider: @escaping @Sendable () async throws -> String?,
        retryPolicy: RetryPolicy,
        delayer: RetryDelaying,
    ) {
        self.baseURL = baseURL
        self.session = session
        self.authTokenProvider = authTokenProvider
        self.retryPolicy = retryPolicy
        self.delayer = delayer

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
    }

    public func send<Response: Decodable & Sendable>(_ endpoint: Endpoint) async throws -> Response {
        let data = try await sendRaw(endpoint)
        do {
            return try decoder.decode(Response.self, from: data)
        } catch {
            throw VikunjaError.decoding(String(describing: error))
        }
    }

    public func send(_ endpoint: Endpoint) async throws {
        _ = try await sendRaw(endpoint)
    }

    public func data(_ endpoint: Endpoint) async throws -> Data {
        try await sendRaw(endpoint)
    }

    public func sendWithResponse<Response: Decodable & Sendable>(_ endpoint: Endpoint) async throws -> (Response, HTTPURLResponse) {
        let (data, response) = try await sendRawWithResponse(endpoint)
        do {
            return try (decoder.decode(Response.self, from: data), response)
        } catch {
            throw VikunjaError.decoding(String(describing: error))
        }
    }

    private func sendRaw(_ endpoint: Endpoint) async throws -> Data {
        try await sendRawWithResponse(endpoint).0
    }

    /// Wraps a rate-limited (429) or temporarily-unavailable (503) failure
    /// so `sendRawWithResponse` knows it's worth retrying; every other
    /// failure propagates out of `attemptRequest` as a plain `VikunjaError`
    /// and is never retried.
    private struct RetryableFailure: Error, Sendable {
        let underlying: VikunjaError
        let retryAfter: TimeInterval?
    }

    private func sendRawWithResponse(_ endpoint: Endpoint) async throws -> (Data, HTTPURLResponse) {
        var attempt = 0
        while true {
            do {
                return try await attemptRequest(endpoint)
            } catch let failure as RetryableFailure {
                guard endpoint.allowsAutomaticRetry, attempt < retryPolicy.maxAttempts - 1 else {
                    throw failure.underlying
                }
                try await delayer.sleep(for: retryPolicy.delay(forAttempt: attempt, retryAfter: failure.retryAfter))
                attempt += 1
            }
        }
    }

    private func attemptRequest(_ endpoint: Endpoint) async throws -> (Data, HTTPURLResponse) {
        guard let url = makeURL(for: endpoint) else {
            throw VikunjaError.invalidInstanceURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method.rawValue
        request.httpBody = endpoint.body
        if let timeoutInterval = endpoint.timeoutInterval {
            request.timeoutInterval = timeoutInterval
        }
        if endpoint.body != nil {
            request.setValue(endpoint.contentType ?? "application/json", forHTTPHeaderField: "Content-Type")
        }
        if let token = try await authTokenProvider() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (field, value) in endpoint.additionalHeaders {
            request.setValue(value, forHTTPHeaderField: field)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Self.requestError(error)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw VikunjaError.network("Received a non-HTTP response from the server")
        }

        NetworkRequestLogging.shared.log(
            method: endpoint.method.rawValue,
            path: endpoint.path,
            statusCode: httpResponse.statusCode,
        )

        try Self.checkAuthentication(path: endpoint.path, status: httpResponse.statusCode, data: data)

        switch httpResponse.statusCode {
        case 200 ... 299:
            return (data, httpResponse)
        case 401:
            Self.logFailedResponse(data, statusCode: 401, endpoint: endpoint)
            throw VikunjaError.unauthorized
        case 400 ... 499 where endpoint.alreadyAppliedCode?.matches(data) == true:
            return (data, httpResponse)
        case 404:
            throw VikunjaError.notFound
        case 412 where Self.errorCode(from: data) == 10004:
            throw VikunjaError.bucketFull
        default:
            let message = Self.errorMessage(data, response: httpResponse)
            Self.logFailedResponse(data, statusCode: httpResponse.statusCode, endpoint: endpoint)
            let error = VikunjaError.server(message: message, statusCode: httpResponse.statusCode)
            guard RetryPolicy.isRetryable(statusCode: httpResponse.statusCode) else { throw error }
            throw RetryableFailure(underlying: error, retryAfter: Self.retryAfterSeconds(from: httpResponse))
        }
    }

    private static func requestError(_ error: Error) -> Error {
        switch (error as? URLError)?.code {
        case .cancelled where Task.isCancelled: CancellationError()
        case .notConnectedToInternet: VikunjaError.offline
        case .timedOut: VikunjaError.timeout
        default: VikunjaError.network(error.localizedDescription)
        }
    }

    /// Preserves structured login failures before formatting the response body for diagnostics.
    private static func checkAuthentication(path: String, status: Int, data: Data) throws {
        if status == 400, ["/api/v1/oauth/token", "/api/v2/oauth/token"].contains(path),
           errorCode(from: data) == 17004 {
            throw OAuthAuthError.rejectedAuthorizationCode
        }
        guard ["/api/v1/login", "/api/v2/login"].contains(path), status == 403 || status == 412 else { return }
        switch errorCode(from: data) {
        case 1011: throw VikunjaError.unauthorized
        case 1012: throw VikunjaError.emailConfirmationRequired
        case 1017: throw VikunjaError.totpRequired
        case 1020: throw VikunjaError.accountDisabled
        // Older servers can send a two-factor challenge without a structured code.
        case nil where status == 412: throw VikunjaError.totpRequired
        default: return
        }
    }

    private static func errorCode(from data: Data) -> Int? {
        (try? JSONDecoder().decode(ProblemDetailDTO.self, from: data))?.code
    }

    private static func retryAfterSeconds(from response: HTTPURLResponse) -> TimeInterval? {
        response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
    }

    /// Builds `VikunjaError.server`'s `message` from a failed response body —
    /// v2's RFC 9457 `application/problem+json` errors get parsed into a
    /// readable `title: detail (code)` line; everything else (v1's ad hoc
    /// error bodies included) falls back to the raw body text.
    private static func errorMessage(_ data: Data, response: HTTPURLResponse) -> String {
        let isProblemJSON = response.value(forHTTPHeaderField: "Content-Type")?
            .contains("application/problem+json") == true
        if isProblemJSON, let message = ProblemDetailDTO.message(from: data) {
            return message
        }
        return String(data: data, encoding: .utf8) ?? "Unknown error"
    }

    /// Logs a failed request for diagnostics (filter Console.app by subsystem
    /// `dev.sergiosuarez.vikunja`). The response body and the request path are
    /// treated as sensitive: Vikunja's error/validation bodies echo back
    /// submitted task content, and task-scoped paths embed task IDs, both of
    /// which count as PII under the project's logging rules. The body is
    /// therefore emitted only in DEBUG builds, and the path is always marked
    /// `.private` so OSLog redacts it off-device. Auth failures (401/403)
    /// never log a body at all, since those responses can carry account
    /// context. `VikunjaError` still surfaces a generic message to the user.
    private static func logFailedResponse(_ data: Data, statusCode: Int, endpoint: Endpoint) {
        let method = endpoint.method.rawValue
        #if DEBUG
        if statusCode != 401, statusCode != 403 {
            let body = String(data: data, encoding: .utf8) ?? "<non-UTF8 body, \(data.count) bytes>"
            apiLogger.error("\(method, privacy: .public) \(endpoint.path, privacy: .private) → \(statusCode, privacy: .public): \(body, privacy: .private)")
            return
        }
        #endif
        apiLogger.error("\(method, privacy: .public) \(endpoint.path, privacy: .private) → \(statusCode, privacy: .public)")
    }

    private func makeURL(for endpoint: Endpoint) -> URL? {
        var components = URLComponents(
            url: baseURL.appendingPathComponent(endpoint.path),
            resolvingAgainstBaseURL: false,
        )
        if !endpoint.queryItems.isEmpty {
            components?.queryItems = endpoint.queryItems
        }
        return components?.url
    }
}

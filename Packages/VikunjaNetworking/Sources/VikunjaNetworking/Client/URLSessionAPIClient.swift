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
        } catch let urlError as URLError where urlError.code == .notConnectedToInternet {
            throw VikunjaError.offline
        } catch let urlError as URLError where urlError.code == .timedOut {
            throw VikunjaError.timeout
        } catch {
            throw VikunjaError.network(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw VikunjaError.network("Received a non-HTTP response from the server")
        }

        NetworkRequestLogging.shared.log(
            method: endpoint.method.rawValue,
            path: endpoint.path,
            statusCode: httpResponse.statusCode,
        )

        switch httpResponse.statusCode {
        case 200 ... 299:
            return (data, httpResponse)
        case 401:
            Self.logFailedResponse(data, statusCode: 401, endpoint: endpoint)
            throw VikunjaError.unauthorized
        case 400 ... 499 where endpoint.alreadyAppliedCode?.matches(data) == true:
            return (data, httpResponse)
        default:
            throw Self.knownRejection(httpResponse.statusCode, data: data, endpoint: endpoint)
                ?? Self.unexpectedFailure(httpResponse, data: data, endpoint: endpoint)
        }
    }

    /// Rejections with an error of their own, which are part of normal use and
    /// not logged as failures.
    private static func knownRejection(_ statusCode: Int, data: Data, endpoint: Endpoint) -> VikunjaError? {
        if let rejection = endpoint.errorsByCode.first(where: { $0.key.matches(data) }) {
            return rejection.value
        }
        switch statusCode {
        case 404:
            return .notFound
        case 412 where ["/api/v1/login", "/api/v2/login"].contains(endpoint.path):
            return .totpRequired
        case 412 where (try? JSONDecoder().decode(ProblemDetailDTO.self, from: data).code) == 10004:
            return .bucketFull
        default:
            return nil
        }
    }

    private static func unexpectedFailure(
        _ response: HTTPURLResponse, data: Data, endpoint: Endpoint,
    ) -> any Error {
        logFailedResponse(data, statusCode: response.statusCode, endpoint: endpoint)
        let error = VikunjaError.server(
            message: errorMessage(data, response: response), statusCode: response.statusCode,
        )
        guard RetryPolicy.isRetryable(statusCode: response.statusCode) else { return error }
        return RetryableFailure(underlying: error, retryAfter: retryAfterSeconds(from: response))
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

import Foundation
import Observation
import VikunjaCore

@MainActor
@Observable
final class OnboardingServerDiscovery {
    struct Server: Equatable {
        let info: VikunjaServerInfo
        /// The server has its own sign-in page.
        let supportsOAuth: Bool
    }

    enum Status: Equatable {
        case searching
        case found(Server)
        case failed(Failure)
    }

    /// Why a lookup didn't find a server, in terms of what the person can do.
    enum Failure: Equatable {
        case offline
        case timedOut
        case unreachable
        case notVikunja
        case serverError(statusCode: Int)

        init(_ error: Error) {
            self = switch error as? VikunjaError {
            case .offline: .offline
            case .timeout: .timedOut
            case .notFound, .decoding, .unauthorized: .notVikunja
            case let .server(_, statusCode): .serverError(statusCode: statusCode)
            default: .unreachable
            }
        }
    }

    private let clientFactory: InstanceClientFactoryProtocol
    private let debounce: Duration
    private let timeout: Duration
    private var checkedURL: URL?
    private var status: Status?

    init(
        clientFactory: InstanceClientFactoryProtocol,
        debounce: Duration = .milliseconds(300),
        timeout: Duration = .seconds(10),
    ) {
        self.clientFactory = clientFactory
        self.debounce = debounce
        self.timeout = timeout
    }

    func status(for url: URL?) -> Status? {
        url == checkedURL ? status : nil
    }

    /// - Parameter isRetry: The person asked for this address again, so there
    ///   is no typing to wait for.
    func lookUp(_ url: URL?, isRetry: Bool = false) async {
        guard !Task.isCancelled else { return }
        if let url, case .found = status(for: url) {
            return
        }

        checkedURL = url
        status = isRetry && url != nil ? .searching : nil
        guard let url else { return }

        do {
            if !isRetry {
                try await Task.sleep(for: debounce)
            }
            try Task.checkCancellation()
            status = .searching

            await probe(url)
        } catch {
            return
        }
    }

    private func probe(_ url: URL) async {
        let provider = clientFactory.makeCapabilityProvider(baseURL: url)
        let deadline = ContinuousClock.now.advanced(by: timeout)
        await withTaskGroup(of: Status.self) { group in
            group.addTask {
                do {
                    let info = try await provider.probeServerInfo()
                    let supportsOAuth = await provider.supports(.oauthServer, in: info)
                    return .found(Server(info: info, supportsOAuth: supportsOAuth))
                } catch {
                    return .failed(Failure(error))
                }
            }
            group.addTask {
                try? await ContinuousClock().sleep(until: deadline)
                return .failed(.timedOut)
            }
            defer { group.cancelAll() }
            guard let result = await group.next(), !Task.isCancelled, checkedURL == url else { return }
            status = ContinuousClock.now < deadline ? result : .failed(.timedOut)
        }
    }
}

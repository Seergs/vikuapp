#if DEBUG
import Foundation
import VikunjaCore
import VikunjaPersistence

/// Device reachability and fake API failures are independently controlled.
actor UITestServerConditions: ReachabilityMonitoring {
    nonisolated enum Operation: String, Sendable {
        case serverInfo
        case readTasks
        case createTask
        case updateTask
        case deleteTask
        case bulkUpdateTasks
        case addRelation
        case readProjects
        case createProject
        case updateProject
        case deleteProject
    }

    nonisolated enum Failure: String, Sendable {
        case unavailable
        case unauthorized
    }

    nonisolated struct Fault: Sendable {
        let delayMilliseconds: Int
        let failure: Failure?
    }

    private var reachable: Bool
    private let delaysInitialUpdate: Bool
    private var statusStreams: [UUID: AsyncStream<Bool>.Continuation] = [:]
    private var regainedStreams: [UUID: AsyncStream<Void>.Continuation] = [:]
    private var instanceFaults: [URL: [Operation: Fault]] = [:]
    private var unavailableInstances: Set<URL> = []

    init(isReachable: Bool, delaysInitialUpdate: Bool) {
        self.reachable = isReachable
        self.delaysInitialUpdate = delaysInitialUpdate
    }

    var isReachable: Bool {
        reachable
    }

    func setReachability(_ value: Bool) {
        guard reachable != value else { return }
        reachable = value
        for stream in statusStreams.values {
            stream.yield(value)
        }
        if value {
            for stream in regainedStreams.values {
                stream.yield(())
            }
        }
    }

    func reachabilityUpdates() async -> AsyncStream<Bool> {
        if delaysInitialUpdate {
            do {
                try await Task.sleep(for: .seconds(6))
            } catch {
                return AsyncStream { $0.finish() }
            }
        }
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: Bool.self)
        statusStreams[id] = continuation
        continuation.yield(reachable)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeStatusStream(id) }
        }
        return stream
    }

    func reachabilityRegained() async -> AsyncStream<Void> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        regainedStreams[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeRegainedStream(id) }
        }
        return stream
    }

    private func removeStatusStream(_ id: UUID) {
        statusStreams[id] = nil
    }

    private func removeRegainedStream(_ id: UUID) {
        regainedStreams[id] = nil
    }

    func setFault(_ fault: Fault?, for operation: Operation, at instance: URL) {
        instanceFaults[instance, default: [:]][operation] = fault
    }

    func setUnavailable(_ unavailable: Bool, at instance: URL) {
        if unavailable {
            unavailableInstances.insert(instance)
        } else {
            unavailableInstances.remove(instance)
        }
    }

    func beforeRequest(_ operation: Operation, at instance: URL) async throws {
        try Task.checkCancellation()
        guard reachable else { throw VikunjaError.offline }
        let fault = instanceFaults[instance]?[operation]
        if let fault, fault.delayMilliseconds > 0 {
            try await Task.sleep(for: .milliseconds(fault.delayMilliseconds))
        }
        try Task.checkCancellation()
        guard reachable else { throw VikunjaError.offline }
        if unavailableInstances.contains(instance) || fault?.failure == .unavailable {
            throw VikunjaError.server(message: "UI test server unavailable", statusCode: 503)
        }
        if fault?.failure == .unauthorized {
            throw VikunjaError.unauthorized
        }
    }
}
#endif

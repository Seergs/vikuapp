#if DEBUG
import Foundation
import Network
import VikunjaCore

/// HTTP control channel for XCUITest. The listener is bound to loopback and
/// accepts commands only with the current test run's randomly generated ID.
/// Without a fake server factory (real-server runs) only reachability is
/// controllable; fake-server commands are rejected.
final nonisolated class UITestControlListener: Sendable {
    private enum RequestError: Error {
        case invalidRequest
        case invalidCredential
        case unknownInstance
        case unknownCommand
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "dev.sergiosuarez.viku.uitesting.control")
    private let runID: UUID
    private let executeCommand: @Sendable (URLComponents) async throws -> Data

    init(port: String, runID: UUID, conditions: UITestServerConditions, factory: UITestClientFactory?) throws {
        guard let number = UInt16(port), number > 0, let port = NWEndpoint.Port(rawValue: number) else {
            throw RequestError.invalidRequest
        }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        self.listener = try NWListener(using: parameters)
        self.runID = runID
        self.executeCommand = { url in
            try await Self.execute(url, conditions: conditions, factory: factory)
        }
    }

    func start() {
        listener.stateUpdateHandler = { state in
            if case let .failed(error) = state {
                fatalError("Cannot bind the UI test control listener: \(error)")
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return connection.cancel() }
            connection.start(queue: queue)
            receiveHeaders(on: connection, buffered: Data())
        }
        listener.start(queue: queue)
    }

    private func receiveHeaders(on connection: NWConnection, buffered: Data) {
        let limit = 8192
        connection.receive(minimumIncompleteLength: 1, maximumLength: limit) { [weak self] chunk, _, complete, error in
            guard let self, error == nil, let chunk else { return connection.cancel() }
            let data = buffered + chunk
            if data.count > limit {
                respond(on: connection, status: 400, data: Data())
            } else if let delimiter = data.range(of: Data("\r\n\r\n".utf8)) {
                guard let headers = String(bytes: data[..<delimiter.lowerBound], encoding: .utf8) else {
                    return respond(on: connection, status: 400, data: Data())
                }
                Task { await self.handle(headers, on: connection) }
            } else if complete {
                connection.cancel()
            } else {
                receiveHeaders(on: connection, buffered: data)
            }
        }
    }

    private func handle(_ headers: String, on connection: NWConnection) async {
        do {
            let lines = headers.components(separatedBy: "\r\n")
            guard let line = lines.first else { throw RequestError.invalidRequest }
            let request = line.split(separator: " ")
            guard request.count == 3, request[0] == "POST",
                  let url = URLComponents(string: String(request[1]))
            else { throw RequestError.invalidRequest }
            guard lines.dropFirst().contains(where: {
                $0.lowercased() == "x-viku-test-run: \(runID.uuidString.lowercased())"
            }) else { throw RequestError.invalidCredential }
            let data = try await executeCommand(url)
            respond(on: connection, status: 200, data: data)
        } catch RequestError.invalidCredential {
            respond(on: connection, status: 403, data: Data())
        } catch {
            respond(on: connection, status: 400, data: Data(String(describing: error).utf8))
        }
    }

    private static func execute(
        _ url: URLComponents, conditions: UITestServerConditions, factory: UITestClientFactory?,
    ) async throws -> Data {
        let query = url.queryItems ?? []
        func parameter(_ name: String) -> String? {
            query.first { $0.name == name }?.value
        }

        if url.path == "/reachability" {
            if let value = parameter("online") {
                guard let online = Bool(value) else { throw RequestError.invalidRequest }
                await conditions.setReachability(online)
            }
            return try await JSONEncoder().encode(conditions.isReachable)
        }

        guard let index = Int(parameter("instance") ?? "0"),
              let instance = factory?.instance(at: index)
        else { throw RequestError.unknownInstance }

        switch url.path {
        case "/unavailable":
            guard let value = parameter("value"), let unavailable = Bool(value) else {
                throw RequestError.invalidRequest
            }
            await conditions.setUnavailable(unavailable, at: instance.url)
        case "/fault":
            let operation = try parseOperation(parameter("operation"))
            let fault = try parseFault(delay: parameter("delay"), failure: parameter("failure"))
            await conditions.setFault(fault, for: operation, at: instance.url)
        case "/tasks":
            return try await instance.tasks.controlSnapshot()
        case "/projects":
            return try await instance.projects.controlSnapshot()
        case "/remove-task":
            guard let task = Int(parameter("task") ?? "") else { throw RequestError.invalidRequest }
            try await instance.tasks.removeRemoteTask(taskID: task)
        case "/edit-priority":
            guard let task = Int(parameter("task") ?? ""),
                  let rawPriority = Int(parameter("priority") ?? ""),
                  let priority = VikunjaTask.Priority(rawValue: rawPriority)
            else { throw RequestError.invalidRequest }
            try await instance.tasks.editRemotePriority(taskID: task, priority: priority)
        default:
            throw RequestError.unknownCommand
        }
        return Data()
    }

    private static func parseOperation(_ value: String?) throws -> UITestServerConditions.Operation {
        guard let value, let operation = UITestServerConditions.Operation(rawValue: value) else {
            throw RequestError.invalidRequest
        }
        return operation
    }

    private static func parseFault(delay: String?, failure: String?) throws -> UITestServerConditions.Fault? {
        guard let delay = Int(delay ?? "0"), (0 ... 60000).contains(delay) else {
            throw RequestError.invalidRequest
        }
        let fault = failure.flatMap(UITestServerConditions.Failure.init(rawValue:))
        if failure != nil, fault == nil {
            throw RequestError.invalidRequest
        }
        if delay == 0, fault == nil {
            return nil
        }
        return UITestServerConditions.Fault(delayMilliseconds: delay, failure: fault)
    }

    private func respond(on connection: NWConnection, status: Int, data: Data) {
        let headers = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\n"
            + "Content-Length: \(data.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(headers.utf8) + data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
#endif

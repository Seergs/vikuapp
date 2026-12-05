import BackgroundTasks
import UIKit
import VikunjaPersistence

/// Owns UIKit assertions separately from database permission. Each callback has
/// its own lease, so finishing widgets cannot revoke a scheduled sync's window.
@MainActor
final class AppExecutionController {
    private let lifecycle: DatabaseExecutionLifecycle
    private var assertions: [UUID: UIBackgroundTaskIdentifier] = [:]
    private var operations: [UUID: Task<Void, Never>] = [:]
    private var completions: [UUID: () -> Void] = [:]

    init(lifecycle: DatabaseExecutionLifecycle) {
        self.lifecycle = lifecycle
    }

    func enterForeground() {
        lifecycle.setForeground(true)
    }

    func enterBackground(operation: @escaping @MainActor () async -> Void) {
        // The assertion buys time for rollback and widget reads. It does not
        // authorize new writes or wait for a network synchronization to finish.
        startBackgroundOperation(allowingWrites: false, operation: operation, completion: {})
        lifecycle.setForeground(false)
    }

    func startBackgroundOperation(
        operation: @escaping @MainActor () async -> Void,
        completion: @escaping () -> Void = {},
    ) {
        startBackgroundOperation(allowingWrites: true, operation: operation, completion: completion)
    }

    private func startBackgroundOperation(
        allowingWrites: Bool,
        operation: @escaping @MainActor () async -> Void,
        completion: @escaping () -> Void,
    ) {
        let id = UUID()
        let assertion = UIApplication.shared.beginBackgroundTask(withName: "FinishDatabaseWork") { [weak self] in
            // UIKit invokes this expiration handler on the main thread. Suspend
            // synchronously before returning execution time, not in a queued Task.
            MainActor.assumeIsolated { self?.expire(id) }
        }
        if assertion != .invalid {
            if allowingWrites {
                lifecycle.beginBackgroundExecution(id)
            }
            completions[id] = completion
            assertions[id] = assertion
            operations[id] = Task { [weak self] in
                await operation()
                await self?.finish(id)
            }
        } else {
            completion()
        }
    }

    /// App Intents provide execution time while perform() is running.
    func withAppIntentExecution<Value>(
        _ operation: @MainActor () async throws -> Value,
    ) async rethrows -> Value {
        let id = lifecycle.beginBackgroundExecution()
        let value: Value
        do {
            value = try await operation()
        } catch {
            await closeDatabaseWindow(id)
            throw error
        }
        await closeDatabaseWindow(id)
        return value
    }

    private func closeDatabaseWindow(_ id: UUID) async {
        lifecycle.endBackgroundExecution(id)
        await lifecycle.waitForSuspendedWrites()
    }

    private func finish(_ id: UUID) async {
        await closeDatabaseWindow(id)
        complete(id)
    }

    private func expire(_ id: UUID) {
        operations[id]?.cancel()
        lifecycle.endBackgroundExecution(id)
        complete(id)
    }

    private func complete(_ id: UUID) {
        operations.removeValue(forKey: id)
        if let assertion = assertions.removeValue(forKey: id) {
            UIApplication.shared.endBackgroundTask(assertion)
        }
        completions.removeValue(forKey: id)?()
    }

    func runScheduledSync(_ task: BGTask, coordinator: SyncCoordinator) {
        let id = lifecycle.beginBackgroundExecution()
        let lifecycle = lifecycle
        let operation = Task {
            await coordinator.syncAllAccounts()
            await closeDatabaseWindow(id)
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = {
            operation.cancel()
            lifecycle.endBackgroundExecution(id)
        }
    }

    /// Give notification actions an expiring assertion as well, so a stalled
    /// request cannot hold the callback's database permission indefinitely.
    func runNotificationAction(
        operation: @escaping @MainActor () async -> Void,
        completion: @escaping () -> Void,
    ) {
        startBackgroundOperation(operation: operation, completion: completion)
    }
}

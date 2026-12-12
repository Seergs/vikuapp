import Foundation

/// An interaction already reloads its source widget when perform() returns.
/// Batch cross-widget requests until accepted writes and their bounded uploads
/// finish; local acceptance and sync callbacks must not issue duplicate reloads.
public actor WidgetTimelineReloads {
    private var interactions: Set<UUID> = []
    private var needsReload = false
    private let taskKinds: Set<String> = [
        VikuWidgetConfig.todayWidgetKind, VikuWidgetConfig.calendarWidgetKind, VikuWidgetConfig.projectWidgetKind,
    ]
    private let reload: @Sendable (Set<String>) async -> Void

    public init(reload: @escaping @Sendable (Set<String>) async -> Void) {
        self.reload = reload
    }

    public func request() async {
        guard interactions.isEmpty else { needsReload = true; return }
        await reload(taskKinds)
    }

    public func duringInteraction(
        _ operation: @Sendable () async throws -> Void,
    ) async throws {
        let id = UUID()
        interactions.insert(id)
        do {
            try await operation()
            await finish(id)
        } catch {
            await finish(id)
            throw error
        }
    }

    private func finish(_ id: UUID) async {
        interactions.remove(id)
        guard interactions.isEmpty else { return }
        guard needsReload else { return }
        needsReload = false
        // WidgetKit reloads the interacted instance. Other instances of
        // any task kind can also show the edited task.
        await reload(taskKinds)
    }
}

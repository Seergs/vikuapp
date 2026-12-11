import Foundation
@testable import Tasks
import Testing
import VikunjaCore

private final class FakeTaskConflictResolver: TaskConflictResolving, @unchecked Sendable {
    var cached: TaskConflict?
    var refreshed: Result<TaskConflict?, Error> = .success(nil)
    var resolveResult: TaskConflict?
    private(set) var resolved: [(seen: TaskConflict, choices: [TaskConflictField: TaskConflictSide])] = []

    func conflict(operationID _: Int64) async throws -> TaskConflict? {
        cached
    }

    func refreshConflict(operationID _: Int64) async throws -> TaskConflict? {
        try refreshed.get()
    }

    func resolveConflict(
        operationID _: Int64, seen: TaskConflict, choices: [TaskConflictField: TaskConflictSide],
    ) async throws -> TaskConflict? {
        resolved.append((seen, choices))
        return resolveResult
    }
}

@MainActor
struct TaskConflictResolutionViewModelTests {
    private static func values(title: String, priority: VikunjaTask.Priority = .unset) -> TaskConflictValues {
        TaskConflictValues(
            title: title, description: "", isDone: false, dueDate: nil, priority: priority,
            project: TaskConflictProject(id: .remote(1), title: "Inbox"), reminders: [],
        )
    }

    /// Title and priority conflict.
    private static func conflict(serverTitle: String = "Theirs") -> TaskConflict {
        TaskConflict(
            taskID: .remote(10),
            base: values(title: "Original"),
            local: values(title: "Mine", priority: .high),
            server: values(title: serverTitle, priority: .low),
            changes: [.title: .conflict, .priority: .conflict],
        )
    }

    private func makeViewModel(
        _ resolver: FakeTaskConflictResolver,
        toasts: FakeToastPresenter = FakeToastPresenter(),
    ) -> TaskConflictResolutionViewModel {
        TaskConflictResolutionViewModel(operationID: 7, resolver: resolver, toastPresenter: toasts)
    }

    @Test
    func `shows the cached conflict and then the server's latest version`() async {
        let resolver = FakeTaskConflictResolver()
        resolver.cached = Self.conflict()
        resolver.refreshed = .success(Self.conflict(serverTitle: "Newest"))
        let viewModel = makeViewModel(resolver)

        await viewModel.load()

        #expect(viewModel.conflict?.server.title == "Newest")
        #expect(viewModel.serverCheck == .current)
    }

    @Test
    func `offline keeps the last known server version`() async {
        let resolver = FakeTaskConflictResolver()
        resolver.cached = Self.conflict()
        resolver.refreshed = .failure(VikunjaError.offline)
        let viewModel = makeViewModel(resolver)

        await viewModel.load()

        #expect(viewModel.conflict == Self.conflict())
        #expect(viewModel.serverCheck == .offline)
    }

    @Test
    func `a conflict resolved by the server check closes the sheet`() async {
        let resolver = FakeTaskConflictResolver()
        resolver.cached = Self.conflict()
        resolver.refreshed = .success(nil)
        let toasts = FakeToastPresenter()
        let viewModel = makeViewModel(resolver, toasts: toasts)

        await viewModel.load()

        #expect(viewModel.phase == .finished)
        #expect(toasts.shownMessages.map(\.style) == [.info])
    }

    @Test
    func `saving needs a choice for every conflicting field`() async {
        let resolver = FakeTaskConflictResolver()
        resolver.cached = Self.conflict()
        resolver.refreshed = .success(Self.conflict())
        let viewModel = makeViewModel(resolver)
        await viewModel.load()

        viewModel.choose(.local, for: .title)
        #expect(!viewModel.canSave)
        viewModel.choose(.server, for: .description)
        #expect(viewModel.choices[.description] == nil)
        viewModel.chooseAll(.server)
        #expect(viewModel.canSave)
        #expect(viewModel.choices == [.title: .server, .priority: .server])
    }

    @Test
    func `saving sends the choices and closes the sheet`() async {
        let resolver = FakeTaskConflictResolver()
        resolver.cached = Self.conflict()
        resolver.refreshed = .success(Self.conflict())
        let toasts = FakeToastPresenter()
        let viewModel = makeViewModel(resolver, toasts: toasts)
        await viewModel.load()
        viewModel.choose(.local, for: .title)
        viewModel.choose(.server, for: .priority)

        await viewModel.save()

        #expect(resolver.resolved.count == 1)
        #expect(resolver.resolved.first?.seen == Self.conflict())
        #expect(resolver.resolved.first?.choices == [.title: .local, .priority: .server])
        #expect(viewModel.phase == .finished)
        #expect(toasts.shownMessages.map(\.style) == [.success])
    }

    @Test
    func `a server change while deciding asks again only for the changed field`() async {
        let resolver = FakeTaskConflictResolver()
        resolver.cached = Self.conflict()
        resolver.refreshed = .success(Self.conflict())
        resolver.resolveResult = Self.conflict(serverTitle: "Changed meanwhile")
        let toasts = FakeToastPresenter()
        let viewModel = makeViewModel(resolver, toasts: toasts)
        await viewModel.load()
        viewModel.chooseAll(.local)

        await viewModel.save()

        #expect(viewModel.conflict?.server.title == "Changed meanwhile")
        #expect(viewModel.choices == [.priority: .local])
        #expect(!viewModel.canSave)
        #expect(toasts.shownMessages.map(\.style) == [.info])
    }
}

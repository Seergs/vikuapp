import Foundation
@testable import Kanban
import Testing
import VikunjaCore

@MainActor
struct KanbanTaskMoveTests {
    @Test
    func `the menu lists columns in order and identifies the current and full columns`() async throws {
        let fixture = Fixture()
        await fixture.viewModel.load()

        let options = try #require(fixture.viewModel.moveOptions(for: fixture.task))
        #expect(options.destinations.map(\.title) == ["Doing", "Done", "Full"])
        #expect(options.sourceBucketID == 10)
        #expect(options.destinations.map(\.isFull) == [false, false, true])

        await fixture.viewModel.moveTask(options, to: 10)
        #expect(fixture.repository.movedTaskIDs.isEmpty)
        #expect(fixture.toast.shownMessages.isEmpty)
    }

    @Test
    func `a full column becomes selectable the next time the menu opens after space frees up`() async throws {
        let fixture = Fixture()
        await fixture.viewModel.load()
        let options = try #require(fixture.viewModel.moveOptions(for: fixture.task))

        await fixture.viewModel.moveTask(options, to: 30)
        #expect(fixture.repository.movedTaskIDs.isEmpty)
        #expect(fixture.toast.shownMessages.isEmpty)
        #expect(fixture.viewModel.buckets[0].tasks.map(\.id) == [fixture.task.id])

        fixture.repository.buckets[2].tasks.removeAll()
        await fixture.viewModel.load()
        await fixture.viewModel.moveTask(options, to: 30)
        #expect(fixture.repository.movedTaskIDs.isEmpty)

        let refreshedOptions = try #require(fixture.viewModel.moveOptions(for: fixture.task))
        await fixture.viewModel.moveTask(refreshedOptions, to: 30)
        #expect(fixture.viewModel.buckets[2].tasks.map(\.id) == [fixture.task.id])
    }

    @Test
    func `choosing a column moves the card and preserves completion behavior`() async throws {
        let fixture = Fixture()
        await fixture.viewModel.load()
        let options = try #require(fixture.viewModel.moveOptions(for: fixture.task))

        await fixture.viewModel.moveTask(options, to: 20)

        #expect(fixture.repository.movedTaskIDs.map(\.taskID) == [fixture.task.id])
        #expect(fixture.repository.movedTaskIDs.map(\.bucketID) == [20])
        #expect(fixture.viewModel.buckets[0].tasks.isEmpty)
        #expect(fixture.viewModel.buckets[1].tasks.map(\.id) == [fixture.task.id])
        #expect(fixture.viewModel.buckets[1].tasks.first?.isDone == true)
    }

    @Test
    func `actions captured from a different board or source column do not move the card`() async throws {
        let fixture = Fixture()
        await fixture.viewModel.load()
        let options = try #require(fixture.viewModel.moveOptions(for: fixture.task))

        fixture.repository.viewID = 8
        await fixture.viewModel.load()
        await fixture.viewModel.moveTask(options, to: 20)
        #expect(fixture.repository.movedTaskIDs.isEmpty)

        fixture.repository.viewID = 7
        fixture.repository.buckets[0].tasks.removeAll()
        fixture.repository.buckets[2].tasks.append(fixture.task)
        await fixture.viewModel.load()
        await fixture.viewModel.moveTask(options, to: 20)
        #expect(fixture.repository.movedTaskIDs.isEmpty)
    }

    @Test
    func `the move checks if the column filled after the menu opened`() async throws {
        let fixture = Fixture()
        await fixture.viewModel.load()
        let options = try #require(fixture.viewModel.moveOptions(for: fixture.task))

        fixture.repository.buckets[1].tasks = [VikunjaTask(id: 3, title: "New task", projectID: 4)]
        await fixture.viewModel.load()
        await fixture.viewModel.moveTask(options, to: 20)

        #expect(fixture.repository.movedTaskIDs.isEmpty)
        #expect(fixture.toast.shownMessages.map(\.style) == [.error])
    }

    @Test
    func `read only boards suppress moves even with a previously captured menu`() async throws {
        let fixture = Fixture()
        await fixture.viewModel.load()
        let options = try #require(fixture.viewModel.moveOptions(for: fixture.task))

        fixture.repository.supportsWrites = false
        await fixture.viewModel.load()
        #expect(fixture.viewModel.moveOptions(for: fixture.task) == nil)
        await fixture.viewModel.moveTask(options, to: 20)
        #expect(fixture.repository.movedTaskIDs.isEmpty)
    }

    @Test
    func `a failed move leaves the card in place and shows the error`() async throws {
        let fixture = Fixture()
        await fixture.viewModel.load()
        let options = try #require(fixture.viewModel.moveOptions(for: fixture.task))
        fixture.repository.moveError = VikunjaError.network("Rejected")

        await fixture.viewModel.moveTask(options, to: 20)

        #expect(fixture.viewModel.buckets[0].tasks.map(\.id) == [fixture.task.id])
        #expect(fixture.viewModel.buckets[1].tasks.isEmpty)
        #expect(fixture.toast.shownMessages.map(\.style) == [.error])
    }

    @Test
    func `a cancelled move leaves the card in place and permits another attempt`() async throws {
        let fixture = Fixture()
        await fixture.viewModel.load()
        let options = try #require(fixture.viewModel.moveOptions(for: fixture.task))
        fixture.repository.moveError = CancellationError()

        await fixture.viewModel.moveTask(options, to: 20)

        #expect(fixture.viewModel.buckets[0].tasks.map(\.id) == [fixture.task.id])
        #expect(fixture.toast.shownMessages.isEmpty)

        fixture.repository.moveError = nil
        await fixture.viewModel.moveTask(options, to: 20)
        #expect(fixture.viewModel.buckets[1].tasks.map(\.id) == [fixture.task.id])
    }

    @MainActor
    private struct Fixture {
        let task = VikunjaTask(id: 1, title: "Task", projectID: 4)
        let repository = FakeBucketRepository()
        let toast = FakeToastPresenter()
        let viewModel: KanbanBoardViewModel

        init() {
            repository.buckets = [
                KanbanBucket(id: 10, title: "Doing", tasks: [task]),
                KanbanBucket(id: 20, title: "Done", isDoneBucket: true, limit: 1),
                KanbanBucket(id: 30, title: "Full", limit: 1, tasks: [
                    VikunjaTask(id: 2, title: "Other task", projectID: 4),
                ]),
            ]
            self.viewModel = KanbanBoardViewModel(
                project: Project(id: 4, title: "Work"), repository: repository,
                syncTrigger: TestScreenSync(), localData: TestScreenSync(), toastPresenter: toast,
            )
        }
    }
}

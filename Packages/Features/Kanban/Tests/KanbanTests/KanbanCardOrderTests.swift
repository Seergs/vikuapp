import Foundation
@testable import Kanban
import Testing
import VikunjaCore

@MainActor
struct KanbanCardOrderTests {
    private static let byPriority = KanbanCardOrder.sorted(TaskSort(field: .priority, direction: .descending))

    @Test
    func `a sorted board arranges every column and manual restores the server order`() async {
        let fixture = Fixture()
        await fixture.viewModel.load()

        fixture.viewModel.setCardOrder(Self.byPriority)

        #expect(fixture.viewModel.buckets[0].tasks.map(\.id) == [2, 3, 1])
        #expect(fixture.viewModel.buckets[1].tasks.map(\.id) == [5, 4])
        fixture.viewModel.setCardOrder(.manual)
        #expect(fixture.viewModel.buckets[0].tasks.map(\.id) == [1, 2, 3])
        #expect(fixture.viewModel.buckets[1].tasks.map(\.id) == [4, 5])
    }

    @Test
    func `the order is remembered per board and never written to the server`() async {
        let fixture = Fixture()
        fixture.store.orders[7] = Self.byPriority
        await fixture.viewModel.load()

        #expect(fixture.viewModel.cardOrder == Self.byPriority)
        #expect(fixture.viewModel.buckets[0].tasks.map(\.id) == [2, 3, 1])

        let byTitle = KanbanCardOrder.sorted(TaskSort(field: .title, direction: .ascending))
        fixture.viewModel.setCardOrder(byTitle)
        #expect(fixture.store.orders[7] == byTitle)
        #expect(fixture.repository.movedTaskIDs.isEmpty)
        #expect(fixture.repository.reorderedTasks.isEmpty)
    }

    @Test
    func `switching boards restores that board's own order`() async {
        let fixture = Fixture()
        fixture.repository.catalog = [
            KanbanViewSummary(id: 7, title: "Sprint"),
            KanbanViewSummary(id: 8, title: "Roadmap"),
        ]
        fixture.repository.boardSnapshots = [7: fixture.repository.buckets, 8: fixture.repository.buckets]
        fixture.store.orders[7] = Self.byPriority

        await fixture.viewModel.start(preferredViewID: 7)
        #expect(fixture.viewModel.cardOrder == Self.byPriority)

        await fixture.viewModel.start(preferredViewID: 8)
        #expect(fixture.viewModel.viewID == 8)
        #expect(fixture.viewModel.cardOrder == .manual)
        #expect(fixture.viewModel.buckets[0].tasks.map(\.id) == [1, 2, 3])
    }

    @Test
    func `a sorted board hides ordering and rejects captured ordering actions`() async throws {
        let fixture = Fixture()
        await fixture.viewModel.load()
        let task = fixture.repository.buckets[0].tasks[1]
        let options = try #require(fixture.viewModel.orderingOptions(for: task))

        #expect(!fixture.viewModel.isOrderingBlockedBySort(for: task))

        fixture.viewModel.setCardOrder(Self.byPriority)
        #expect(fixture.viewModel.orderingOptions(for: task) == nil)
        #expect(fixture.viewModel.isOrderingBlockedBySort(for: task))
        await fixture.viewModel.reorderTask(options, to: .top)
        #expect(fixture.repository.reorderedTasks.isEmpty)

        fixture.viewModel.setCardOrder(.manual)
        #expect(fixture.viewModel.orderingOptions(for: task)?.placements == [.top, .bottom])
        #expect(!fixture.viewModel.isOrderingBlockedBySort(for: task))
    }

    @Test
    func `a sorted board explains blocked ordering only where ordering could apply`() async {
        let fixture = Fixture()
        fixture.repository.buckets.append(KanbanBucket(id: 30, title: "Solo", tasks: [
            VikunjaTask(id: 6, title: "Alone", projectID: 4),
        ]))
        await fixture.viewModel.load()
        fixture.viewModel.setCardOrder(Self.byPriority)

        #expect(!fixture.viewModel.isOrderingBlockedBySort(for: fixture.repository.buckets[2].tasks[0]))

        fixture.repository.supportsWrites = false
        await fixture.viewModel.load()
        #expect(!fixture.viewModel.isOrderingBlockedBySort(for: fixture.repository.buckets[0].tasks[0]))
    }

    @Test
    func `moving to another column keeps working and lands in sorted place`() async {
        let fixture = Fixture()
        await fixture.viewModel.load()
        fixture.viewModel.setCardOrder(Self.byPriority)

        let moved = await fixture.viewModel.moveTask(taskID: 2, to: fixture.viewModel.buckets[1])

        #expect(moved)
        #expect(fixture.repository.movedTaskIDs.map(\.bucketID) == [20])
        #expect(fixture.viewModel.buckets[1].tasks.map(\.id) == [2, 5, 4])
        #expect(fixture.viewModel.buckets[0].tasks.map(\.id) == [3, 1])
    }

    @Test
    func `choosing an order before a board resolves changes nothing`() {
        let fixture = Fixture()

        fixture.viewModel.setCardOrder(Self.byPriority)

        #expect(fixture.viewModel.cardOrder == .manual)
        #expect(fixture.store.orders.isEmpty)
    }

    @MainActor
    private struct Fixture {
        let repository = FakeBucketRepository()
        let store = FakeCardOrderStore()
        let viewModel: KanbanBoardViewModel

        init() {
            repository.buckets = [
                KanbanBucket(id: 10, title: "To Do", tasks: [
                    VikunjaTask(id: 1, title: "Low", priority: .low, projectID: 4),
                    VikunjaTask(id: 2, title: "Urgent", priority: .urgent, projectID: 4),
                    VikunjaTask(id: 3, title: "Medium", priority: .medium, projectID: 4),
                ]),
                KanbanBucket(id: 20, title: "Doing", tasks: [
                    VikunjaTask(id: 4, title: "Unset", projectID: 4),
                    VikunjaTask(id: 5, title: "High", priority: .high, projectID: 4),
                ]),
            ]
            self.viewModel = KanbanBoardViewModel(
                project: Project(id: 4, title: "Work"), repository: repository,
                orderingRepository: repository, cardOrderStore: store,
                syncTrigger: TestScreenSync(), localData: TestScreenSync(), toastPresenter: FakeToastPresenter(),
            )
        }
    }
}

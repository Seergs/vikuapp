import Foundation
@testable import Kanban
import Testing
import VikunjaCore

@MainActor
struct KanbanBoardViewModelTests {
    @Test(arguments: [false, true])
    func `a menu completion command does not invert a state already applied by sync`(isDone: Bool) async {
        let repository = FakeBucketRepository()
        let current = VikunjaTask(id: 1, title: "Task", isDone: isDone, projectID: 4)
        var captured = current
        captured.isDone = !isDone
        repository.buckets = [
            KanbanBucket(id: 1, title: "To Do", tasks: isDone ? [] : [current]),
            KanbanBucket(id: 2, title: "Done", isDoneBucket: true, tasks: isDone ? [current] : []),
        ]
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"), repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(), toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()

        await viewModel.setCompletion(captured, isDone: isDone)

        #expect(viewModel.task(id: current.id)?.isDone == isDone)
        #expect(repository.movedTaskIDs.isEmpty)
    }

    @Test
    func `completion actions on alternating cards keep each tasks state independent`() async throws {
        let repository = FakeBucketRepository()
        let open = VikunjaTask(id: 1, title: "Open", projectID: 4)
        let done = VikunjaTask(id: 2, title: "Done", isDone: true, projectID: 4)
        let untouched = VikunjaTask(id: 3, title: "Untouched", projectID: 4)
        repository.buckets = [
            KanbanBucket(id: 1, title: "To Do", tasks: [open, untouched]),
            KanbanBucket(id: 2, title: "Done", isDoneBucket: true, tasks: [done]),
        ]
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"), repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(), toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()

        await viewModel.toggleDone(open)
        #expect(try #require(viewModel.task(id: open.id)).isDone)
        #expect(try #require(viewModel.task(id: done.id)).isDone)

        await viewModel.toggleDone(done)
        #expect(try #require(viewModel.task(id: open.id)).isDone)
        #expect(try #require(viewModel.task(id: done.id)).isDone == false)
        #expect(try #require(viewModel.task(id: untouched.id)).isDone == false)

        // An older card value must not make the next action use an obsolete state.
        await viewModel.toggleDone(open)
        #expect(try #require(viewModel.task(id: open.id)).isDone == false)
        #expect(repository.movedTaskIDs.map(\.taskID) == [open.id, done.id, open.id])
    }

    @Test
    func `load populates buckets from the repository`() async {
        let repository = FakeBucketRepository()
        repository.buckets = [
            KanbanBucket(id: 1, title: "To Do", tasks: [VikunjaTask(id: 1, title: "Write report", projectID: 4)]),
            KanbanBucket(id: 2, title: "Done", isDoneBucket: true),
        ]
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"),
            repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.load()

        #expect(viewModel.loadState == .loaded)
        #expect(viewModel.buckets.map(\.title) == ["To Do", "Done"])
        #expect(viewModel.buckets[0].tasks.map(\.title) == ["Write report"])
    }

    @Test
    func `load surfaces a failure message when the repository throws`() async {
        let repository = FakeBucketRepository()
        repository.fetchError = .network("offline")
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"),
            repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.load()

        #expect(viewModel.loadState.failureMessage != nil)
    }

    @Test
    func `move task relocates it to the target bucket and persists through the repository`() async {
        let repository = FakeBucketRepository()
        let task = VikunjaTask(id: 1, title: "Write report", projectID: 4)
        repository.buckets = [
            KanbanBucket(id: 1, title: "To Do", tasks: [task]),
            KanbanBucket(id: 2, title: "Doing"),
        ]
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"),
            repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()

        let sourceWasRemoved = await viewModel.moveTask(taskID: task.id, to: viewModel.buckets[1])

        #expect(sourceWasRemoved)
        #expect(viewModel.buckets[0].tasks.isEmpty)
        #expect(viewModel.buckets[1].tasks.map(\.id) == [1])
        #expect(repository.movedTaskIDs.map(\.bucketID) == [2])
    }

    @Test
    func `move task plays a success haptic only when landing in the done bucket`() async {
        let repository = FakeBucketRepository()
        let task = VikunjaTask(id: 1, title: "Write report", projectID: 4)
        repository.buckets = [
            KanbanBucket(id: 1, title: "To Do", tasks: [task]),
            KanbanBucket(id: 2, title: "Done", isDoneBucket: true),
        ]
        let haptics = FakeHapticPresenter()
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"),
            repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            toastPresenter: FakeToastPresenter(),
            hapticPresenter: haptics,
        )
        await viewModel.load()

        await viewModel.moveTask(task, to: viewModel.buckets[1])

        #expect(haptics.played == [.success])
    }

    @Test
    func `move task rolls back the board and shows a toast when the local persistence fails it`() async {
        let repository = FakeBucketRepository()
        let task = VikunjaTask(id: 1, title: "Write report", projectID: 4)
        repository.buckets = [
            KanbanBucket(id: 1, title: "To Do", tasks: [task]),
            KanbanBucket(id: 2, title: "Doing"),
        ]
        repository.moveError = VikunjaError.network("offline")
        let toastPresenter = FakeToastPresenter()
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"),
            repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            toastPresenter: toastPresenter,
        )
        await viewModel.load()

        let sourceWasRemoved = await viewModel.moveTask(taskID: task.id, to: viewModel.buckets[1])

        #expect(!sourceWasRemoved)
        #expect(viewModel.buckets[0].tasks.map(\.id) == [1])
        #expect(viewModel.buckets[1].tasks.isEmpty)
        #expect(toastPresenter.shownMessages.map(\.style) == [.error])
    }

    @Test
    func `move task is a no op when the task is already in the target bucket`() async {
        let repository = FakeBucketRepository()
        let task = VikunjaTask(id: 1, title: "Write report", projectID: 4)
        repository.buckets = [KanbanBucket(id: 1, title: "To Do", tasks: [task])]
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"),
            repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()

        let sourceWasRemoved = await viewModel.moveTask(taskID: task.id, to: viewModel.buckets[0])

        #expect(!sourceWasRemoved)
        #expect(repository.movedTaskIDs.isEmpty)
    }

    @Test
    func `a committed move with a failed snapshot read keeps its visible source recoverable`() async {
        let repository = FakeBucketRepository()
        let task = VikunjaTask(id: 1, title: "Write report", projectID: 4)
        repository.buckets = [
            KanbanBucket(id: 1, title: "To Do", tasks: [task]),
            KanbanBucket(id: 2, title: "Doing"),
        ]
        repository.afterMove = { repository.fetchError = .network("Snapshot unavailable") }
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"), repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()

        let sourceWasRemoved = await viewModel.moveTask(taskID: task.id, to: viewModel.buckets[1])

        #expect(!sourceWasRemoved)
        #expect(viewModel.buckets[0].tasks.map(\.id) == [task.id])
        #expect(repository.buckets[0].tasks.isEmpty)

        repository.fetchError = nil
        await viewModel.load()
        #expect(viewModel.buckets[0].tasks.isEmpty)
        #expect(viewModel.buckets[1].tasks.map(\.id) == [task.id])
    }

    @Test(arguments: [false, true])
    func `moves to full buckets are rejected using current capacity`(isDoneBucket: Bool) async {
        let repository = FakeBucketRepository()
        let task = VikunjaTask(id: 1, title: "Write report", projectID: 4)
        let staleDestination = KanbanBucket(id: 2, title: "Limited", isDoneBucket: isDoneBucket, limit: 1)
        repository.buckets = [
            KanbanBucket(id: 1, title: "To Do", tasks: [task]),
            KanbanBucket(id: 2, title: "Limited", isDoneBucket: isDoneBucket, limit: 1, tasks: [
                VikunjaTask(id: .local(UUID()), title: "Pending offline task", projectID: 4),
            ]),
        ]
        let toast = FakeToastPresenter()
        let haptics = FakeHapticPresenter()
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"), repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            toastPresenter: toast, hapticPresenter: haptics,
        )
        await viewModel.load()
        await viewModel.moveTask(task, to: staleDestination)

        #expect(repository.movedTaskIDs.isEmpty)
        #expect(viewModel.buckets == repository.buckets)
        #expect(viewModel.buckets[0].tasks == [task])
        #expect(toast.shownMessages.map(\.style) == [.error])
        #expect(haptics.played.isEmpty)

        // Once capacity becomes available, retry the same move successfully.
        repository.buckets[1].tasks = []
        await viewModel.load()
        await viewModel.moveTask(task, to: staleDestination)
        #expect(repository.movedTaskIDs.map(\.bucketID) == [2])
        #expect(viewModel.buckets[0].tasks.isEmpty)
        #expect(viewModel.buckets[1].tasks.map(\.id) == [task.id])
    }

    @Test func `returning to a full source bucket is a silent no op`() async {
        let repository = FakeBucketRepository()
        let task = VikunjaTask(id: 1, title: "Task", projectID: 4)
        repository.buckets = [KanbanBucket(id: 1, title: "Full", limit: 1, tasks: [task])]
        let toast = FakeToastPresenter()
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"), repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(), toastPresenter: toast,
        )
        await viewModel.load()
        await viewModel.moveTask(task, to: viewModel.buckets[0])
        #expect(repository.movedTaskIDs.isEmpty)
        #expect(toast.shownMessages.isEmpty)
        #expect(viewModel.buckets[0].tasks == [task])
    }

    @Test
    func `create task in bucket writes through the repository and renders the committed local copy`() async {
        let repository = FakeBucketRepository()
        repository.buckets = [KanbanBucket(id: 1, title: "To Do")]
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"),
            repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()

        let created = await viewModel.createTask(title: "New card", in: viewModel.buckets[0])

        #expect(created)
        #expect(viewModel.buckets[0].tasks.map(\.title) == ["New card"])
        #expect(repository.createdTasks.map(\.bucketID) == [1])
    }

    @Test
    func `create task shows a toast and leaves the bucket unchanged when the local persistence fails it`() async {
        let repository = FakeBucketRepository()
        repository.buckets = [KanbanBucket(id: 1, title: "To Do")]
        repository.createError = VikunjaError.network("offline")
        let toastPresenter = FakeToastPresenter()
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"),
            repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            toastPresenter: toastPresenter,
        )
        await viewModel.load()

        let created = await viewModel.createTask(title: "New card", in: viewModel.buckets[0])

        #expect(!created)
        #expect(viewModel.buckets[0].tasks.isEmpty)
        #expect(toastPresenter.shownMessages.map(\.style) == [.error])
    }

    @Test
    func `toggle done on a pending task moves it into the done bucket`() async {
        let repository = FakeBucketRepository()
        let task = VikunjaTask(id: 1, title: "Write report", projectID: 4)
        repository.buckets = [
            KanbanBucket(id: 1, title: "To Do", tasks: [task]),
            KanbanBucket(id: 2, title: "Done", isDoneBucket: true),
        ]
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"),
            repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()

        await viewModel.toggleDone(task)

        #expect(viewModel.buckets[0].tasks.isEmpty)
        #expect(viewModel.buckets[1].tasks.map(\.id) == [1])
        #expect(repository.movedTaskIDs.map(\.bucketID) == [2])
    }

    @Test
    func `toggle done on a completed task uses the default bucket fallback`() async {
        let repository = FakeBucketRepository()
        let task = VikunjaTask(id: 1, title: "Ship release", isDone: true, projectID: 4)
        repository.buckets = [
            KanbanBucket(id: 1, title: "To Do"),
            KanbanBucket(id: 2, title: "Done", isDoneBucket: true, tasks: [task]),
        ]
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"),
            repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()

        await viewModel.toggleDone(task)

        #expect(viewModel.buckets[1].tasks.isEmpty)
        #expect(viewModel.buckets[0].tasks.map(\.id) == [1])
        #expect(repository.movedTaskIDs.map(\.bucketID) == [1])
    }

    @Test
    func `completion without a done bucket changes state without moving`() async {
        let repository = FakeBucketRepository()
        let task = VikunjaTask(id: 1, title: "Write report", projectID: 4)
        repository.buckets = [KanbanBucket(id: 1, title: "To Do", tasks: [task])]
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"),
            repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()

        await viewModel.toggleDone(task)

        #expect(repository.movedTaskIDs.isEmpty)
        #expect(viewModel.task(id: task.id)?.isDone == true)
    }

    @Test func `creation checks current occupancy even when the caller holds an older bucket`() async {
        let repository = FakeBucketRepository()
        let oldBucket = KanbanBucket(id: 1, title: "Limited", limit: 1)
        repository.buckets = [oldBucket]
        let toast = FakeToastPresenter()
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"), repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(), toastPresenter: toast,
        )
        await viewModel.load()
        await viewModel.createTask(title: "First", in: oldBucket)
        let created = await viewModel.createTask(title: "Second", in: oldBucket)
        #expect(!created)
        #expect(repository.createdTasks.count == 1)
        #expect(viewModel.buckets[0].isFull)
        #expect(toast.shownMessages.map(\.style) == [.error])
    }
}

extension KanbanBoardViewModelTests {
    @Test func `reopening uses the configured default even when another column is first`() async {
        let repository = FakeBucketRepository()
        let task = VikunjaTask(id: 1, title: "Task", isDone: true, projectID: 4)
        repository.defaultBucketID = 3
        repository.buckets = [
            KanbanBucket(id: 1, title: "First"),
            KanbanBucket(id: 2, title: "Done", isDoneBucket: true, tasks: [task]),
            KanbanBucket(id: 3, title: "Default"),
        ]
        let toast = FakeToastPresenter()
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"), repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(), toastPresenter: toast,
        )
        await viewModel.load()
        await viewModel.setCompletion(task, isDone: false)
        #expect(repository.movedTaskIDs.map(\.bucketID) == [3])
        #expect(viewModel.task(id: task.id)?.isDone == false)
        #expect(toast.shownMessages.isEmpty)
    }

    @Test func `reopening into a full default shows one toast and preserves the task`() async {
        let repository = FakeBucketRepository()
        let task = VikunjaTask(id: 1, title: "Task", isDone: true, projectID: 4)
        repository.buckets = [
            KanbanBucket(
                id: 1, title: "Default", limit: 1, tasks: [VikunjaTask(id: 2, title: "Occupant", projectID: 4)],
            ),
            KanbanBucket(id: 2, title: "Done", isDoneBucket: true, tasks: [task]),
        ]
        let toast = FakeToastPresenter()
        let viewModel = KanbanBoardViewModel(
            project: Project(id: 4, title: "Work"), repository: repository,
            syncTrigger: TestScreenSync(), localData: TestScreenSync(), toastPresenter: toast,
        )
        await viewModel.load()
        await viewModel.toggleDone(task)
        #expect(viewModel.task(id: task.id)?.isDone == true)
        #expect(repository.movedTaskIDs.isEmpty)
        #expect(toast.shownMessages.count == 1)
        let capacityError = VikunjaError.bucketCapacity(column: "Default", project: "Work")
        let expected = capacityError.completionFailureMessage(isDone: false)
        #expect(toast.shownMessages.first?.message == expected)
    }
}

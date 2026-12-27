import Foundation
@testable import Home
import Testing
import VikunjaCore

@MainActor
struct TodayViewModelTests {
    @Test
    func `favorite membership follows local reloads and completion rolls back on failure`() async {
        let task = VikunjaTask(id: 1, title: "Favorite", projectID: 1)
        let repository = FakeTaskRepository()
        repository.tasks = [task, VikunjaTask(id: 2, title: "Other task", projectID: 1)]
        let projects = FakeProjectRepository()
        projects.projects = [Project(id: 1, title: "Work"), Project(id: -1, title: "Favorites")]
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: repository, bulkUpdateRepository: repository,
            projectRepository: projects,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.load()
        #expect(viewModel.pendingFavorites.isEmpty)

        repository.favoriteTaskIDs = [task.id]
        await viewModel.load()
        #expect(viewModel.pendingFavorites == [task])
        #expect(viewModel.tasks.count == 2)

        repository.failingProjectIDs = [-1]
        await viewModel.load()
        #expect(viewModel.pendingFavorites == [task])

        repository.updateError = VikunjaError.network("Offline")
        await viewModel.toggleDone(task)
        #expect(viewModel.pendingFavorites == [task])

        repository.updateError = nil
        await viewModel.toggleDone(task)
        #expect(viewModel.pendingFavorites.isEmpty)
        #expect(viewModel.tasks.first(where: { $0.id == task.id })?.isDone == true)

        repository.failingProjectIDs = []
        repository.favoriteTaskIDs = []
        await viewModel.load()
        #expect(viewModel.pendingFavorites.isEmpty)
    }

    @Test func `bulk deletion removes accepted tasks retains failures and preserves hidden tasks`() async {
        let repository = FakeTaskRepository()
        repository.tasks = [
            VikunjaTask(id: 1, title: "First", projectID: 1),
            VikunjaTask(id: 2, title: "Rejected", projectID: 1),
            VikunjaTask(id: 3, title: "Hidden", projectID: 1),
        ]
        repository.failingDeleteIDs = [2]
        let projects = FakeProjectRepository()
        projects.projects = [Project(id: 1, title: "Work")]
        let toast = FakeToastPresenter()
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: repository, bulkUpdateRepository: repository,
            projectRepository: projects,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: toast,
        )
        await viewModel.load()
        viewModel.bulkSelection.begin()
        viewModel.bulkSelection.selectAll(viewModel.tasks)
        let visible = Array(viewModel.tasks.prefix(2))

        await viewModel.deleteSelectedTasks(visibleTasks: visible)

        #expect(viewModel.tasks.map(\.id) == [2, 3])
        #expect(viewModel.bulkSelection.selectedIDs == [2])
        #expect(toast.shownMessages.count == 1)
        #expect(toast.shownMessages.last?.style == .error)

        repository.failingDeleteIDs = []
        await viewModel.deleteSelectedTasks(visibleTasks: viewModel.tasks)

        #expect(viewModel.tasks.map(\.id) == [3])
        #expect(repository.deletedTaskIDs == [1, 2])
        #expect(!viewModel.bulkSelection.isSelecting)
        #expect(toast.shownMessages.count == 2)
    }

    @Test
    func `load merges tasks across every project`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [
            Project(id: 1, title: "Work"),
            Project(id: 2, title: "Personal"),
        ]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [
            VikunjaTask(id: 1, title: "Write report", projectID: 1),
            VikunjaTask(id: 2, title: "Buy groceries", projectID: 2),
        ]
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.load()

        #expect(viewModel.loadState == .loaded)
        #expect(Set(viewModel.tasks.map(\.id)) == [1, 2])
        #expect(viewModel.projectsByID[1]?.title == "Work")
        #expect(viewModel.projectsByID[2]?.title == "Personal")
    }

    @Test
    func `offline tasks retain their project for detail navigation`() async {
        let project = Project(id: .local(UUID()), title: "Offline project")
        let task = VikunjaTask(id: .local(UUID()), title: "Offline task", projectID: project.id)
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [project]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [task]
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.load()

        #expect(viewModel.tasks == [task])
        #expect(viewModel.projectsByID[task.projectID] == project)
    }

    @Test
    func `load drops A task list whose project fetch fails`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [
            Project(id: 1, title: "Work"),
            Project(id: 2, title: "Personal"),
        ]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [
            VikunjaTask(id: 1, title: "Write report", projectID: 1),
            VikunjaTask(id: 2, title: "Buy groceries", projectID: 2),
        ]
        taskRepository.failingProjectIDs = [2]
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.load()

        #expect(viewModel.loadState == .loaded)
        #expect(viewModel.tasks.map(\.id) == [1])
    }

    @Test
    func `load surfaces A friendly message when fetching projects fails`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.fetchError = .network("offline")
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: FakeTaskRepository(), bulkUpdateRepository: FakeTaskRepository(),
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.load()

        #expect(viewModel.loadState == .failure("Couldn't reach that server. Check the address and your connection."))
        #expect(viewModel.tasks.isEmpty)
    }

    @Test
    func `toggle done persists the flipped state through the repository`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [VikunjaTask(id: 1, title: "Write report", isDone: false, projectID: 1)]
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()

        await viewModel.toggleDone(viewModel.tasks[0])

        #expect(viewModel.tasks[0].isDone == true)
    }

    @Test
    func `toggle done reverts when the server rejects the update`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [VikunjaTask(id: 1, title: "Write report", isDone: false, projectID: 1)]
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()
        taskRepository.updateError = .network("offline")

        await viewModel.toggleDone(viewModel.tasks[0])

        #expect(viewModel.tasks[0].isDone == false)
    }

    @Test
    func `set priority persists the new priority through the repository`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [VikunjaTask(id: 1, title: "Write report", priority: .low, projectID: 1)]
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()

        await viewModel.setPriority(viewModel.tasks[0], to: .urgent)

        #expect(viewModel.tasks[0].priority == .urgent)
    }

    @Test
    func `set priority reverts when the server rejects the update`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [VikunjaTask(id: 1, title: "Write report", priority: .low, projectID: 1)]
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()
        taskRepository.updateError = .network("offline")

        await viewModel.setPriority(viewModel.tasks[0], to: .urgent)

        #expect(viewModel.tasks[0].priority == .low)
    }

    @Test
    func `set due date persists the new due date through the repository`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [VikunjaTask(id: 1, title: "Write report", projectID: 1)]
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()
        let newDate = Date(timeIntervalSince1970: 0)

        await viewModel.setDueDate(viewModel.tasks[0], to: newDate)

        #expect(viewModel.tasks[0].dueDate == newDate)
    }

    @Test
    func `set due date reverts when the server rejects the update`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let taskRepository = FakeTaskRepository()
        let original = VikunjaTask(id: 1, title: "Write report", dueDate: Date(timeIntervalSince1970: 0), projectID: 1)
        taskRepository.tasks = [original]
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()
        taskRepository.updateError = .network("offline")

        await viewModel.setDueDate(viewModel.tasks[0], to: nil)

        #expect(viewModel.tasks[0].dueDate == original.dueDate)
    }

    @Test
    func `toggle label adds A label through the label repository`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [VikunjaTask(id: 1, title: "Write report", projectID: 1)]
        let labelRepository = FakeLabelRepository()
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: labelRepository,
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()
        let label = Label(id: 5, title: "Urgent", hexColor: "ff0000")

        await viewModel.toggleLabel(viewModel.tasks[0], label)

        #expect(viewModel.tasks[0].labels == [label])
        #expect(labelRepository.addedLabelIDs.map(\.labelID) == [5])
    }

    @Test
    func `toggle label removes an already attached label`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let taskRepository = FakeTaskRepository()
        let label = Label(id: 5, title: "Urgent", hexColor: "ff0000")
        taskRepository.tasks = [VikunjaTask(id: 1, title: "Write report", projectID: 1, labels: [label])]
        let labelRepository = FakeLabelRepository()
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: labelRepository,
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()

        await viewModel.toggleLabel(viewModel.tasks[0], label)

        #expect(viewModel.tasks[0].labels.isEmpty)
        #expect(labelRepository.removedLabelIDs.map(\.labelID) == [5])
    }

    @Test
    func `toggle label reverts when the server rejects it`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [VikunjaTask(id: 1, title: "Write report", projectID: 1)]
        let labelRepository = FakeLabelRepository()
        labelRepository.addError = .network("offline")
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: labelRepository,
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()
        let label = Label(id: 5, title: "Urgent", hexColor: "ff0000")

        await viewModel.toggleLabel(viewModel.tasks[0], label)

        #expect(viewModel.tasks[0].labels.isEmpty)
    }

    @Test
    func `create and add label creates then attaches the new label`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [VikunjaTask(id: 1, title: "Write report", projectID: 1)]
        let labelRepository = FakeLabelRepository()
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: labelRepository,
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()

        let created = await viewModel.createAndAddLabel(viewModel.tasks[0], title: "Urgent", hexColor: "ff0000")
        #expect(created == viewModel.allLabels.last)
        #expect(created != nil)

        #expect(viewModel.allLabels.map(\.title) == ["Urgent"])
        #expect(viewModel.tasks[0].labels.map(\.title) == ["Urgent"])
        #expect(labelRepository.addedLabelIDs.count == 1)
    }

    @Test
    func `add relation persists through the relation repository and shows A success toast`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [VikunjaTask(id: 1, title: "Write report", projectID: 1)]
        let relationRepository = FakeTaskRelationRepository()
        let toastPresenter = FakeToastPresenter()
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: relationRepository,
            toastPresenter: toastPresenter,
        )
        await viewModel.load()
        let candidate = TaskRelation(id: 9, title: "Draft appendix", projectID: 1)

        await viewModel.addRelation(candidate, kind: .related, to: viewModel.tasks[0])

        #expect(relationRepository.addedRelations.map(\.kind) == [.related])
        #expect(relationRepository.addedRelations.map(\.otherTaskID) == [9])
        #expect(relationRepository.addedRelations.map(\.taskID) == [1])
        #expect(viewModel.tasks[0].otherRelations[.related]?.map(\.id) == [9])
        #expect(viewModel.tasks[0].hasRelations)
        #expect(toastPresenter.shownMessages.map(\.message) == ["Relation added"])
    }

    @Test
    func `add relation shows an error toast when the server rejects it`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [VikunjaTask(id: 1, title: "Write report", projectID: 1)]
        let relationRepository = FakeTaskRelationRepository()
        relationRepository.addError = .network("offline")
        let toastPresenter = FakeToastPresenter()
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: relationRepository,
            toastPresenter: toastPresenter,
        )
        await viewModel.load()

        await viewModel.addRelation(
            TaskRelation(id: 9, title: "Draft appendix", projectID: 1), kind: .related, to: viewModel.tasks[0],
        )

        #expect(viewModel.tasks[0].hasRelations == false)
        #expect(toastPresenter.shownMessages.map(\.style) == [.error])
    }

    @Test
    func `search tasks for relation includes linked tasks and excludes self`() async throws {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [
            VikunjaTask(
                id: 1, title: "Write report", projectID: 1,
                dependsOn: [TaskRelation(id: 3, title: "Approve brief", projectID: 1)],
            ),
            VikunjaTask(id: 3, title: "Approve brief", projectID: 1),
            VikunjaTask(id: 9, title: "Draft appendix", projectID: 1),
        ]
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()
        let task = try #require(viewModel.tasks.first { $0.id == 1 })

        await viewModel.searchTasksForRelation(for: task, query: "a")

        #expect(viewModel.relationSearchResults.map(\.id) == [3, 9])
    }

    @Test
    func `load relation suggestions populates from the tasks own project excluding self`() async throws {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work"), Project(id: 2, title: "Personal")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [
            VikunjaTask(id: 1, title: "Write report", projectID: 1),
            VikunjaTask(id: 2, title: "Outline", projectID: 1),
            VikunjaTask(id: 9, title: "Unrelated", projectID: 2),
        ]
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()
        let task = try #require(viewModel.tasks.first { $0.id == 1 })

        await viewModel.loadRelationSuggestions(for: task)

        #expect(viewModel.relationSearchResults.map(\.id) == [2])
    }

    @Test
    func `completing a task plays a success haptic but un-completing does not`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [VikunjaTask(id: 1, title: "Write report", isDone: false, projectID: 1)]
        let haptics = FakeHapticPresenter()
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
            hapticPresenter: haptics,
        )
        await viewModel.load()

        await viewModel.toggleDone(viewModel.tasks[0])
        #expect(haptics.played == [.success])

        await viewModel.toggleDone(viewModel.tasks[0])
        #expect(haptics.played == [.success])
    }

    // MARK: pinned selection

    @Test
    func `title is Today when nothing is pinned`() {
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: FakeTaskRepository(), bulkUpdateRepository: FakeTaskRepository(),
            projectRepository: FakeProjectRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        #expect(viewModel.title == "Today")
        #expect(viewModel.pinnedSelection == nil)
    }

    @Test
    func `title reflects the cached pin before load resolves`() {
        let cached = CachedHomeSelection(id: 7, title: "Work", hexColor: "00ff00", kind: .project)
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: FakeTaskRepository(), bulkUpdateRepository: FakeTaskRepository(),
            projectRepository: FakeProjectRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
            homeSelectionCache: FakeHomeSelectionCaching(cached: cached),
        )

        #expect(viewModel.title == "Work")
    }

    @Test
    func `load fetches only the pinned project's own tasks`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work"), Project(id: 2, title: "Personal")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [
            VikunjaTask(id: 1, title: "Write report", projectID: 1),
            VikunjaTask(id: 2, title: "Buy groceries", projectID: 2),
        ]
        let cache = FakeHomeSelectionCaching(
            cached: CachedHomeSelection(id: 1, title: "Work", hexColor: "", kind: .project),
        )
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
            homeSelectionCache: cache,
        )

        await viewModel.load()

        #expect(viewModel.loadState == .loaded)
        #expect(viewModel.tasks.map(\.id) == [1])
        #expect(viewModel.title == "Work")
        #expect(viewModel.pinnedSelection?.id == 1)
    }

    @Test
    func `load fetches a pinned saved filter by its negative id, same as a real project`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work"), Project(id: -2, title: "My Open Tasks")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [VikunjaTask(id: 1, title: "Write report", projectID: -2)]
        let cache = FakeHomeSelectionCaching(
            cached: CachedHomeSelection(id: -2, title: "My Open Tasks", hexColor: "", kind: .savedFilter),
        )
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
            homeSelectionCache: cache,
        )

        await viewModel.load()

        #expect(viewModel.tasks.map(\.id) == [1])
    }

    @Test
    func `load refreshes the cache when the pinned project was renamed or recolored`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Renamed", hexColor: "00ff00")]
        let cache = FakeHomeSelectionCaching(
            cached: CachedHomeSelection(id: 1, title: "Old Name", hexColor: "ff0000", kind: .project),
        )
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: FakeTaskRepository(), bulkUpdateRepository: FakeTaskRepository(),
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
            homeSelectionCache: cache,
        )

        await viewModel.load()

        #expect(viewModel.title == "Renamed")
        #expect(cache.cached?.title == "Renamed")
        #expect(cache.cached?.hexColor == "00ff00")
    }

    @Test
    func `load falls back to Today and clears the pin when it no longer exists`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 2, title: "Personal")]
        let taskRepository = FakeTaskRepository()
        taskRepository.tasks = [VikunjaTask(id: 9, title: "Water plants", projectID: 2)]
        let cache = FakeHomeSelectionCaching(
            cached: CachedHomeSelection(id: 1, title: "Deleted Project", hexColor: "", kind: .project),
        )
        let toastPresenter = FakeToastPresenter()
        let viewModel = TodayViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            taskRepository: taskRepository, bulkUpdateRepository: taskRepository,
            projectRepository: projectRepository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: toastPresenter,
            homeSelectionCache: cache,
        )

        await viewModel.load()

        #expect(viewModel.pinnedSelection == nil)
        #expect(viewModel.title == "Today")
        #expect(viewModel.tasks.map(\.id) == [9])
        #expect(cache.cached == nil)
        #expect(toastPresenter.shownMessages.map(\.style) == [.error])
    }
}

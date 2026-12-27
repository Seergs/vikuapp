import Foundation
@testable import Tasks
import Testing
import VikunjaCore
import VikuUI

private struct OfflineSync: SyncTriggering {
    func hasInitialSnapshot() async throws -> Bool {
        true
    }

    func prepare() async throws {}
    func refresh(scope: SyncScope) async throws {
        throw VikunjaError.offline
    }
}

@MainActor
struct TaskDetailViewModelTests {
    @Test
    func `cancelled attachment load stays retryable without showing an error`() async {
        let attachments = FakeTaskAttachmentRepository()
        attachments.fetchError = CancellationError()
        let toast = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Cached", projectID: 1),
            project: Project(id: 1, title: "Work"), repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(), relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(), attachmentRepository: attachments,
            projectRepository: FakeProjectRepository(), toastPresenter: toast,
        )
        await viewModel.loadAttachments()
        #expect(viewModel.attachmentsLoadState == .idle)
        #expect(toast.shownMessages.isEmpty)
        attachments.fetchError = VikunjaError.offline
        await viewModel.loadAttachments()
        #expect(viewModel.attachmentsLoadState.failureMessage != nil)
        attachments.fetchError = nil
        await viewModel.loadAttachments()
        #expect(viewModel.attachmentsLoadState == .loaded)
        #expect(viewModel.attachments.isEmpty)
    }

    @Test
    func `offline refresh keeps the task and avoids a second attachment error`() async {
        let repository = FakeTaskRepository()
        let task = VikunjaTask(id: 1, title: "Cached", projectID: 1)
        repository.tasks = [task]
        let attachments = FakeTaskAttachmentRepository()
        attachments.fetchError = VikunjaError.network("Attachment fetch should not run")
        let toast = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: OfflineSync(), localData: TestScreenSync(), task: task,
            project: Project(id: 1, title: "Work"), repository: repository,
            labelRepository: FakeLabelRepository(), relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(), attachmentRepository: attachments,
            projectRepository: FakeProjectRepository(), toastPresenter: toast,
        )
        await viewModel.load()
        await viewModel.refresh()
        #expect(viewModel.task == task)
        #expect(viewModel.loadState == .loaded)
        #expect(viewModel.attachmentsLoadState == .idle)
        #expect(toast.shownMessages.count == 1)
        #expect(toast.shownMessages.first?.style == .info)
    }

    @Test
    func `starts with the task passed in at construction`() {
        let repository = FakeTaskRepository()
        let task = VikunjaTask(id: 1, title: "Write report", projectID: 1)
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: task,
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        #expect(viewModel.task == task)
        #expect(viewModel.loadState == .idle)
    }

    @Test
    func `load replaces the task with the repositorys fresher copy`() async {
        let repository = FakeTaskRepository()
        repository.tasks = [
            VikunjaTask(id: 1, title: "Write report", description: "Add the missing appendix", projectID: 1),
        ]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.load()

        #expect(viewModel.loadState == .loaded)
        #expect(viewModel.task.description == "Add the missing appendix")
    }

    @Test
    func `load surfaces A friendly message on failure`() async {
        let repository = FakeTaskRepository()
        repository.fetchError = .network("offline")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.load()

        #expect(viewModel.loadState == .failure("Couldn't reach that server. Check the address and your connection."))
    }

    @Test
    func `a slower in-flight load does not clobber A priority edit issued after it`() async {
        // Reproduces the reported bug: the screen's own initial `load()` is
        // still in flight (slow network) when the user edits priority. The
        // edit's own request finishes first and should win — `load()`'s
        // later, stale response must not revert it.
        let repository = FakeTaskRepository()
        repository.tasks = [VikunjaTask(id: 1, title: "Write report", priority: .unset, projectID: 1)]
        repository.fetchTaskDelay = .milliseconds(100)
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        let loadTask = Task { await viewModel.load() }
        try? await Task.sleep(for: .milliseconds(10))
        await viewModel.setPriority(.urgent)
        await loadTask.value

        #expect(viewModel.task.priority == .urgent)
    }

    @Test
    func `a slower in-flight load does not clobber A label toggle issued after it`() async {
        let repository = FakeTaskRepository()
        repository.tasks = [VikunjaTask(id: 1, title: "Write report", projectID: 1)]
        repository.fetchTaskDelay = .milliseconds(100)
        let labelRepository = FakeLabelRepository()
        let label = Label(id: 1, title: "Design", hexColor: "8B5CF6")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: labelRepository,
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        let loadTask = Task { await viewModel.load() }
        try? await Task.sleep(for: .milliseconds(10))
        await viewModel.toggleLabel(label)
        await loadTask.value

        #expect(viewModel.task.labels == [label])
    }

    @Test
    func `toggle done persists the flipped state through the repository`() async {
        let repository = FakeTaskRepository()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", isDone: false, projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.toggleDone()

        #expect(viewModel.task.isDone == true)
    }

    @Test
    func `toggle done preserves relations the update response doesnt echo`() async {
        let repository = FakeTaskRepository()
        let task = VikunjaTask(
            id: 1,
            title: "Write report",
            isDone: false,
            projectID: 1,
            subtasks: [TaskRelation(id: 2, title: "Outline", isDone: true, projectID: 1)],
            dependsOn: [TaskRelation(id: 3, title: "Approve brief", isDone: false, projectID: 1)],
            blocks: [TaskRelation(id: 4, title: "Publish", isDone: false, projectID: 1)],
            otherRelations: [.related: [TaskRelation(id: 5, title: "Related memo", isDone: false, projectID: 1)]],
        )
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: task,
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.toggleDone()

        #expect(viewModel.task.isDone == true)
        #expect(viewModel.task.subtasks == task.subtasks)
        #expect(viewModel.task.dependsOn == task.dependsOn)
        #expect(viewModel.task.blocks == task.blocks)
        #expect(viewModel.task.otherRelations == task.otherRelations)
    }

    @Test
    func `toggle done reverts when the server rejects the update`() async {
        let repository = FakeTaskRepository()
        repository.updateError = .network("offline")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", isDone: false, projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.toggleDone()

        #expect(viewModel.task.isDone == false)
    }

    @Test
    func `reopening a task rejected for capacity reverts and shows one error toast`() async {
        let repository = FakeTaskRepository()
        repository.updateError = .bucketCapacity(column: "Por hacer", project: "Trabajo")
        let toast = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", isDone: true, projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: toast,
        )

        await viewModel.toggleDone()

        #expect(viewModel.task.isDone)
        #expect(toast.shownMessages.count == 1)
        let capacityError = VikunjaError.bucketCapacity(column: "Por hacer", project: "Trabajo")
        #expect(toast.shownMessages.first?.message == capacityError
            .completionFailureMessage(isDone: false))
        #expect(toast.shownMessages.first?.style == .error)
    }

    @Test
    func `completing a task plays a success haptic but un-completing does not`() async {
        let haptics = FakeHapticPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", isDone: false, projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
            hapticPresenter: haptics,
        )

        await viewModel.toggleDone()
        #expect(haptics.played == [.success])

        await viewModel.toggleDone()
        #expect(haptics.played == [.success])
    }

    @Test
    func `set due date persists the chosen date`() async {
        let repository = FakeTaskRepository()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        let dueDate = Date(timeIntervalSince1970: 1_700_000_000)

        await viewModel.setDueDate(dueDate)

        #expect(viewModel.task.dueDate == dueDate)
    }

    @Test
    func `set due date reverts when the server rejects the update`() async {
        let repository = FakeTaskRepository()
        repository.updateError = .network("offline")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.setDueDate(Date())

        #expect(viewModel.task.dueDate == nil)
    }

    @Test
    func `set priority persists the chosen priority`() async {
        let repository = FakeTaskRepository()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.setPriority(.urgent)

        #expect(viewModel.task.priority == .urgent)
    }

    @Test
    func `set priority reverts when the server rejects the update`() async {
        let repository = FakeTaskRepository()
        repository.updateError = .network("offline")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.setPriority(.high)

        #expect(viewModel.task.priority == .unset)
    }

    @Test
    func `set title persists the new title`() async {
        let repository = FakeTaskRepository()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.setTitle("Write annual report")

        #expect(viewModel.task.title == "Write annual report")
    }

    @Test
    func `set title reverts when the server rejects the update`() async {
        let repository = FakeTaskRepository()
        repository.updateError = .network("offline")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.setTitle("Write annual report")

        #expect(viewModel.task.title == "Write report")
    }

    @Test
    func `set description persists the new description`() async {
        let repository = FakeTaskRepository()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.setDescription("Quarterly numbers and highlights.")

        #expect(viewModel.task.description == "Quarterly numbers and highlights.")
    }

    @Test
    func `set description reverts when the server rejects the update`() async {
        let repository = FakeTaskRepository()
        repository.updateError = .network("offline")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", description: "Original", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.setDescription("Changed")

        #expect(viewModel.task.description == "Original")
    }

    @Test
    func `add reminder appends and persists the new reminder`() async {
        let repository = FakeTaskRepository()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        let reminder = TaskReminder(reminder: Date(timeIntervalSince1970: 1_700_000_000))

        let error = await viewModel.addReminder(reminder)

        #expect(error == nil)
        #expect(viewModel.task.reminders == [reminder])
        #expect(repository.updatedTasks.last?.reminders == [reminder])
    }

    @Test(arguments: [false, true])
    func `add reminder reports a failure and rolls back`(fromDetail: Bool) async {
        let repository = FakeTaskRepository()
        let toast = FakeToastPresenter()
        let updateError = VikunjaError.network("offline")
        repository.updateError = updateError
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: toast,
        )

        let reminder = TaskReminder(reminder: Date())
        if fromDetail {
            await viewModel.addReminderFromDetail(reminder)
            #expect(toast.shownMessages.map(\.message) == [updateError.displayMessage])
            #expect(toast.shownMessages.first?.style == .error)
        } else {
            let error = await viewModel.addReminder(reminder)
            #expect(error == updateError.displayMessage)
            #expect(toast.shownMessages.isEmpty)
        }

        #expect(viewModel.task.reminders.isEmpty)
    }

    @Test
    func `update reminder replaces the entry at the given index`() async {
        let repository = FakeTaskRepository()
        let original = TaskReminder(reminder: Date(timeIntervalSince1970: 1_700_000_000))
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1, reminders: [original]),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        let replacement = TaskReminder(reminder: Date(timeIntervalSince1970: 1_800_000_000))

        let error = await viewModel.updateReminder(at: 0, matching: original, to: replacement)

        #expect(error == nil)
        #expect(viewModel.task.reminders == [replacement])
    }

    @Test
    func `remove reminder deletes the entry at the given index`() async {
        let repository = FakeTaskRepository()
        let reminder = TaskReminder(reminder: Date(timeIntervalSince1970: 1_700_000_000))
        let other = TaskReminder(reminder: Date(timeIntervalSince1970: 1_800_000_000))
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1, reminders: [reminder, other]),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        let error = await viewModel.removeReminder(at: 0, matching: reminder)

        #expect(error == nil)
        #expect(viewModel.task.reminders == [other])
        #expect(repository.updatedTasks.last?.reminders == [other])
    }

    @Test
    func `stale reminder selections cannot edit or delete a different reminder`() async {
        let repository = FakeTaskRepository()
        let original = TaskReminder(reminder: Date(timeIntervalSince1970: 1_700_000_000))
        let remaining = TaskReminder(reminder: Date(timeIntervalSince1970: 1_800_000_000))
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1, reminders: [original, remaining]),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        let removal = await viewModel.removeReminder(at: 0, matching: original)
        let staleEdit = await viewModel.updateReminder(at: 0, matching: original, to: original)
        let staleRemoval = await viewModel.removeReminder(at: 0, matching: original)

        #expect(removal == nil)
        #expect(staleEdit != nil)
        #expect(staleRemoval != nil)
        #expect(viewModel.task.reminders == [remaining])
        #expect(repository.updatedTasks.count == 1)
    }

    @Test
    func `load all labels populates from the repository`() async {
        let labelRepository = FakeLabelRepository()
        labelRepository.labels = [Label(id: 1, title: "Design", hexColor: "8B5CF6")]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: labelRepository,
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.loadAllLabels()

        #expect(viewModel.allLabels == labelRepository.labels)
    }

    @Test
    func `toggle label adds an unattached label and persists the association`() async {
        let labelRepository = FakeLabelRepository()
        let label = Label(id: 1, title: "Design", hexColor: "8B5CF6")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: labelRepository,
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.toggleLabel(label)

        #expect(viewModel.task.labels == [label])
        #expect(labelRepository.addedLabelIDs.map(\.labelID) == [1])
    }

    @Test
    func `toggle label removes an attached label and persists the association`() async {
        let labelRepository = FakeLabelRepository()
        let label = Label(id: 1, title: "Design", hexColor: "8B5CF6")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1, labels: [label]),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: labelRepository,
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.toggleLabel(label)

        #expect(viewModel.task.labels.isEmpty)
        #expect(labelRepository.removedLabelIDs.map(\.labelID) == [1])
    }

    @Test
    func `toggle label reverts when the server rejects the association`() async {
        let labelRepository = FakeLabelRepository()
        labelRepository.addError = .network("offline")
        let label = Label(id: 1, title: "Design", hexColor: "8B5CF6")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: labelRepository,
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.toggleLabel(label)

        #expect(viewModel.task.labels.isEmpty)
    }

    @Test
    func `create and add label creates then attaches the new label`() async {
        let labelRepository = FakeLabelRepository()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: labelRepository,
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        let created = await viewModel.createAndAddLabel(title: "Urgent", hexColor: "EF4444")
        #expect(created == viewModel.allLabels.last)
        #expect(created != nil)

        #expect(viewModel.task.labels.map(\.title) == ["Urgent"])
        #expect(viewModel.allLabels.map(\.title) == ["Urgent"])
        #expect(labelRepository.addedLabelIDs.count == 1)
    }

    @Test
    func `create and add label does nothing when creation fails`() async {
        let labelRepository = FakeLabelRepository()
        labelRepository.createError = .network("offline")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: labelRepository,
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        let created = await viewModel.createAndAddLabel(title: "Urgent", hexColor: "EF4444")
        #expect(created == nil)

        #expect(viewModel.task.labels.isEmpty)
        #expect(viewModel.allLabels.isEmpty)
    }

    @Test
    func `add relation appends to the named field for subtask depends on and blocks`() async {
        let relationRepository = FakeTaskRelationRepository()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: relationRepository,
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        let subtask = TaskRelation(id: 2, title: "Outline", projectID: 1)
        let dependency = TaskRelation(id: 3, title: "Approve brief", projectID: 1)
        let blocked = TaskRelation(id: 4, title: "Publish", projectID: 1)

        await viewModel.addRelation(subtask, kind: .subtask)
        await viewModel.addRelation(dependency, kind: .blocked)
        await viewModel.addRelation(blocked, kind: .blocking)

        #expect(viewModel.task.subtasks == [subtask])
        #expect(viewModel.task.dependsOn == [dependency])
        #expect(viewModel.task.blocks == [blocked])
        #expect(relationRepository.addedRelations.map(\.kind) == [.subtask, .blocked, .blocking])
        #expect(relationRepository.addedRelations.map(\.otherTaskID) == [2, 3, 4])
    }

    @Test
    func `add relation appends to other relations for every other kind`() async {
        let relationRepository = FakeTaskRelationRepository()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: relationRepository,
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        let related = TaskRelation(id: 6, title: "Related memo", projectID: 1)

        await viewModel.addRelation(related, kind: .related)

        #expect(viewModel.task.otherRelations[.related] == [related])
    }

    @Test
    func `adding a relation on an unsynced task queues it instead of being blocked`() async {
        let relationRepository = FakeTaskRelationRepository()
        let task = VikunjaTask(id: .local(UUID()), title: "Write report", projectID: .local(UUID()))
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: task,
            project: Project(id: .local(UUID()), title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: relationRepository,
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        let subtask = TaskRelation(id: .local(UUID()), title: "Outline", projectID: task.projectID)

        await viewModel.addRelation(subtask, kind: .subtask)

        #expect(viewModel.task.subtasks == [subtask])
        #expect(relationRepository.addedRelations.map(\.taskID) == [task.id])
    }

    @Test
    func `add relation reverts when the server rejects it`() async {
        let relationRepository = FakeTaskRelationRepository()
        relationRepository.addError = .network("offline")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: relationRepository,
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.addRelation(TaskRelation(id: 2, title: "Outline", projectID: 1), kind: .subtask)

        #expect(viewModel.task.subtasks.isEmpty)
    }

    @Test
    func `add relation shows A success toast`() async {
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )

        await viewModel.addRelation(TaskRelation(id: 2, title: "Outline", projectID: 1), kind: .subtask)

        #expect(toastPresenter.shownMessages.map(\.message) == ["Relation added"])
    }

    @Test
    func `add relation does not show A toast when the server rejects it`() async {
        let relationRepository = FakeTaskRelationRepository()
        relationRepository.addError = .network("offline")
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: relationRepository,
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )

        await viewModel.addRelation(TaskRelation(id: 2, title: "Outline", projectID: 1), kind: .subtask)

        #expect(toastPresenter.shownMessages.isEmpty)
    }

    @Test
    func `make quick add task view model preselects the tasks project and prefills the title`() {
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 4),
            project: Project(id: 4, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        let quickAddViewModel = viewModel.makeQuickAddTaskViewModel(prefilledTitle: "Buy milk", relationKind: .subtask)

        #expect(quickAddViewModel.input == "Buy milk")
        #expect(quickAddViewModel.displayProject?.id == 4)
        #expect(quickAddViewModel.relationContext?.kind == .subtask)
    }

    @Test
    func `make quick add task view model wires the syntax store so shortcuts still parse`() {
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 4),
            project: Project(id: 4, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
            syntaxStore: FakeQuickAddSyntaxStore(syntax: .vikunja),
        )
        let quickAddViewModel = viewModel.makeQuickAddTaskViewModel(prefilledTitle: "Buy milk", relationKind: .subtask)

        quickAddViewModel.input = "Buy milk !4"

        #expect(quickAddViewModel.priority == .urgent)
        #expect(quickAddViewModel.parsed.title == "Buy milk")
    }

    @Test
    func `make quick add task view model links the created task on save`() async {
        let relationRepository = FakeTaskRelationRepository()
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 4),
            project: Project(id: 4, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: relationRepository,
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )
        let quickAddViewModel = viewModel.makeQuickAddTaskViewModel(prefilledTitle: "Buy milk", relationKind: .subtask)

        await quickAddViewModel.load()
        let created = await quickAddViewModel.save()

        #expect(created?.title == "Buy milk")
        #expect(viewModel.task.subtasks.map(\.title) == ["Buy milk"])
        #expect(relationRepository.addedRelations.map(\.kind) == [.subtask])
        #expect(toastPresenter.shownMessages.map(\.message) == ["Task created in Work and linked"])
    }

    @Test
    func `make quick add task view model shows A failure toast when linking fails`() async {
        let relationRepository = FakeTaskRelationRepository()
        relationRepository.addError = .network("offline")
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 4),
            project: Project(id: 4, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: relationRepository,
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )
        let quickAddViewModel = viewModel.makeQuickAddTaskViewModel(prefilledTitle: "Buy milk", relationKind: .subtask)

        await quickAddViewModel.load()
        let created = await quickAddViewModel.save()

        #expect(created?.title == "Buy milk")
        #expect(viewModel.task.subtasks.isEmpty)
        #expect(toastPresenter.shownMessages.map(\.message) == ["Task created in Work, but couldn't be linked"])
        #expect(toastPresenter.shownMessages.map(\.style) == [.error])
    }

    @Test
    func `remove relation drops from the named field and persists the removal`() async {
        let relationRepository = FakeTaskRelationRepository()
        let subtask = TaskRelation(id: 2, title: "Outline", projectID: 1)
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1, subtasks: [subtask]),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: relationRepository,
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.removeRelation(subtask, kind: .subtask)

        #expect(viewModel.task.subtasks.isEmpty)
        #expect(relationRepository.removedRelations.map(\.otherTaskID) == [2])
    }

    @Test
    func `remove relation reverts when the server rejects it`() async {
        let relationRepository = FakeTaskRelationRepository()
        relationRepository.removeError = .network("offline")
        let subtask = TaskRelation(id: 2, title: "Outline", projectID: 1)
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1, subtasks: [subtask]),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: relationRepository,
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.removeRelation(subtask, kind: .subtask)

        #expect(viewModel.task.subtasks == [subtask])
    }

    @Test
    func `toggle done for relation flips the local relation and persists through the fetched task`() async {
        let repository = FakeTaskRepository()
        let subtask = TaskRelation(id: 2, title: "Outline", isDone: false, projectID: 1)
        repository.tasks = [VikunjaTask(id: 2, title: "Outline", isDone: false, projectID: 1)]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1, subtasks: [subtask]),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.toggleDone(for: subtask, kind: .subtask)

        #expect(viewModel.task.subtasks == [TaskRelation(id: 2, title: "Outline", isDone: true, projectID: 1)])
    }

    @Test
    func `toggle done for relation reverts when fetching the related task fails`() async {
        let repository = FakeTaskRepository()
        repository.fetchError = .network("offline")
        let subtask = TaskRelation(id: 2, title: "Outline", isDone: false, projectID: 1)
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1, subtasks: [subtask]),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.toggleDone(for: subtask, kind: .subtask)

        #expect(viewModel.task.subtasks == [subtask])
    }

    @Test
    func `search tasks for relation includes linked tasks and excludes self`() async {
        let repository = FakeTaskRepository()
        repository.searchResults = [
            VikunjaTask(id: 1, title: "Write report", projectID: 1),
            VikunjaTask(id: 2, title: "Outline", projectID: 1),
            VikunjaTask(id: 3, title: "Approve brief", projectID: 1),
            VikunjaTask(id: 9, title: "Draft appendix", projectID: 1),
        ]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(
                id: 1,
                title: "Write report",
                projectID: 1,
                subtasks: [TaskRelation(id: 2, title: "Outline", projectID: 1)],
                dependsOn: [TaskRelation(id: 3, title: "Approve brief", projectID: 1)],
            ),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.searchTasksForRelation(query: "a")

        #expect(viewModel.relationSearchResults.map(\.id) == [2, 3, 9])
    }

    @Test
    func `search tasks for relation falls back to project suggestions for A blank query`() async {
        let repository = FakeTaskRepository()
        repository.searchResults = [VikunjaTask(id: 9, title: "Draft appendix", projectID: 1)]
        repository.tasks = [VikunjaTask(id: 8, title: "Outline appendix", projectID: 1)]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.searchTasksForRelation(query: "   ")

        #expect(viewModel.relationSearchResults.map(\.id) == [8])
    }

    @Test
    func `load relation suggestions populates from the current project including linked tasks and excluding self`(
    ) async {
        let repository = FakeTaskRepository()
        repository.tasks = [
            VikunjaTask(id: 1, title: "Write report", projectID: 1),
            VikunjaTask(id: 2, title: "Outline", projectID: 1),
            VikunjaTask(id: 9, title: "Draft appendix", projectID: 1),
            VikunjaTask(id: 10, title: "Unrelated in another project", projectID: 2),
        ]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(
                id: 1,
                title: "Write report",
                projectID: 1,
                subtasks: [TaskRelation(id: 2, title: "Outline", projectID: 1)],
            ),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.loadRelationSuggestions()

        #expect(viewModel.relationSearchResults.map(\.id) == [2, 9])
    }

    @Test
    func `search tasks for relation leaves results empty on failure`() async {
        let repository = FakeTaskRepository()
        repository.searchError = .network("offline")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.searchTasksForRelation(query: "report")

        #expect(viewModel.relationSearchResults.isEmpty)
    }

    @Test
    func `load all projects populates from the repository`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 2, title: "Personal"), Project(id: 3, title: "Health")]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: projectRepository,
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.loadAllProjects()

        #expect(viewModel.allProjects == projectRepository.projects)
    }

    @Test
    func `project title resolves the current project without loading all projects`() {
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        #expect(viewModel.projectTitle(forProjectID: 1) == "Work")
    }

    @Test
    func `project title resolves any loaded project`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 2, title: "Personal")]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: projectRepository,
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.loadAllProjects()

        #expect(viewModel.projectTitle(forProjectID: 2) == "Personal")
        #expect(viewModel.projectTitle(forProjectID: 999) == nil)
    }

    @Test
    func `load comments populates from the repository`() async {
        let commentRepository = FakeTaskCommentRepository()
        let author = User(id: 2, username: "sam", name: "Sam")
        commentRepository.comments = [
            TaskComment(id: 1, comment: "Looks good", author: author, created: Date(), updated: Date()),
        ]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: commentRepository,
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.loadComments()

        #expect(viewModel.comments == commentRepository.comments)
        #expect(viewModel.commentsLoadState == .loaded)
    }

    @Test
    func `load comments surfaces A friendly message on failure`() async {
        let commentRepository = FakeTaskCommentRepository()
        commentRepository.fetchError = .network("offline")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: commentRepository,
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.loadComments()

        let unreachable = ScreenLoadState<Void>.failure(
            "Couldn't reach that server. Check the address and your connection.",
        )
        #expect(viewModel.commentsLoadState == unreachable)
    }

    @Test
    func `load attachments populates from the repository`() async {
        let attachmentRepository = FakeTaskAttachmentRepository()
        attachmentRepository.attachments = [
            TaskAttachment(
                id: 1,
                taskID: 1,
                fileName: "spec.pdf",
                mimeType: "application/pdf",
                sizeBytes: 2048,
                created: Date(),
                createdBy: User(id: 2, username: "sam"),
            ),
        ]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: attachmentRepository,
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.loadAttachments()

        #expect(viewModel.attachments == attachmentRepository.attachments)
        #expect(viewModel.attachmentsLoadState == .loaded)
    }

    @Test(arguments: [false, true])
    func `failed or cancelled attachment refresh preserves the displayed list`(cancelled: Bool) async {
        let attachmentRepository = FakeTaskAttachmentRepository()
        let existing = TaskAttachment(
            id: 1, taskID: 1, fileName: "spec.pdf", mimeType: "application/pdf",
            sizeBytes: 2048, created: Date(), createdBy: User(id: 2, username: "sam"),
        )
        attachmentRepository.attachments = [existing]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"), repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(), relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(), attachmentRepository: attachmentRepository,
            projectRepository: FakeProjectRepository(), toastPresenter: FakeToastPresenter(),
        )
        await viewModel.loadAttachments()
        #expect(viewModel.attachments == [existing])

        attachmentRepository.attachments = []
        if cancelled {
            attachmentRepository.fetchError = CancellationError()
        } else {
            attachmentRepository.fetchError = VikunjaError.network("Later page failed")
        }
        await viewModel.loadAttachments()

        #expect(viewModel.attachments == [existing])
        #expect(viewModel.attachmentsLoadState == .loaded)
        #expect(attachmentRepository.downloadedPreviewSizes.isEmpty)
    }

    @Test
    func `load attachments surfaces A friendly message on failure`() async {
        let attachmentRepository = FakeTaskAttachmentRepository()
        attachmentRepository.fetchError = VikunjaError.network("offline")
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: attachmentRepository,
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.loadAttachments()

        let unreachable = ScreenLoadState<Void>.failure(
            "Couldn't reach that server. Check the address and your connection.",
        )
        #expect(viewModel.attachmentsLoadState == unreachable)
    }

    @Test
    func `upload attachment appends the created attachment and toasts success`() async {
        let attachmentRepository = FakeTaskAttachmentRepository()
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 7, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: attachmentRepository,
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )

        await viewModel.uploadAttachment(data: Data("hello".utf8), fileName: "notes.txt", mimeType: "text/plain")

        #expect(viewModel.attachments.map(\.fileName) == ["notes.txt"])
        #expect(attachmentRepository.uploaded.map(\.taskID) == [7])
        #expect(attachmentRepository.uploaded.first?.size == 5)
        #expect(viewModel.isUploadingAttachment == false)
        #expect(toastPresenter.shownMessages.contains { $0.style == .success })
    }

    @Test(arguments: [
        (TaskAttachmentUploadError.tooLarge as (any Error)?, "The file is too large."),
        (nil, "Couldn't add the attachment."),
    ])
    func `upload attachment surfaces the applicable error toast without confirming the upload`(
        error: (any Error)?, message: String,
    ) async {
        let attachmentRepository = FakeTaskAttachmentRepository()
        attachmentRepository.uploadError = error
        attachmentRepository.confirmsUpload = error != nil
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 7, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: attachmentRepository,
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )

        await viewModel.uploadAttachment(data: Data(), fileName: "x.bin", mimeType: "application/octet-stream")

        #expect(viewModel.attachments.isEmpty)
        #expect(viewModel.isUploadingAttachment == false)
        #expect(toastPresenter.shownMessages.count == 1)
        #expect(toastPresenter.shownMessages.first?.style == .error)
        #expect(toastPresenter.shownMessages.first?.message == message)
    }

    @Test
    func `inserting a description image confirms an attachment without editing the task`() async throws {
        let repository = FakeTaskRepository()
        let attachments = FakeTaskAttachmentRepository()
        let task = VikunjaTask(id: 7, title: "Write report", description: "<p>Saved</p>", projectID: 1)
        let instance = try #require(URL(string: "https://example.test/vikunja/api/v2/"))
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: task, project: Project(id: 1, title: "Work"),
            repository: repository, labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(), attachmentRepository: attachments,
            projectRepository: FakeProjectRepository(), toastPresenter: FakeToastPresenter(),
            instanceURL: instance,
        )
        await viewModel.loadAttachments()
        let image = PickedFile(data: Data([1, 2, 3]), fileName: "image.png", mimeType: "image/png")

        attachments.isOffline = true
        await #expect(throws: VikunjaError.offline) { try await viewModel.uploadDescriptionImage(image) }
        #expect(attachments.uploaded.isEmpty)
        #expect(viewModel.attachments.isEmpty)

        attachments.isOffline = false
        attachments.uploadError = TaskAttachmentUploadError.tooLarge
        await #expect(throws: TaskAttachmentUploadError.tooLarge) { try await viewModel.uploadDescriptionImage(image) }
        #expect(viewModel.attachments.isEmpty)
        #expect(!viewModel.isUploadingAttachment)

        attachments.uploadError = nil
        let source = try await viewModel.uploadDescriptionImage(image)
        #expect(source == "https://example.test/vikunja/api/v1/tasks/7/attachments/100")
        #expect(InlineImageSource.resolve(source, instanceURL: instance) == .attachment(taskID: 7, attachmentID: 100))
        #expect(attachments.uploaded.map(\.taskID) == [7])
        #expect(viewModel.attachments.map(\.fileName) == ["image.png"])
        #expect(viewModel.task.description == "<p>Saved</p>")
    }

    @Test
    func `attachment data returns the repository bytes`() async {
        let attachmentRepository = FakeTaskAttachmentRepository()
        attachmentRepository.downloadData = [5: Data("PDFBYTES".utf8)]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: attachmentRepository,
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        let attachment = TaskAttachment(
            id: 5,
            taskID: 1,
            fileName: "spec.pdf",
            mimeType: "application/pdf",
            sizeBytes: 8,
            created: Date(),
            createdBy: User(id: 2, username: "sam"),
        )

        let data = await viewModel.attachmentData(for: attachment)

        #expect(data == Data("PDFBYTES".utf8))
        #expect(attachmentRepository.downloadedPreviewSizes == [nil])
    }

    @Test
    func `attachment data toasts and returns nil on failure`() async {
        let attachmentRepository = FakeTaskAttachmentRepository()
        attachmentRepository.downloadError = .network("offline")
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: attachmentRepository,
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )
        let attachment = TaskAttachment(
            id: 5,
            taskID: 1,
            fileName: "spec.pdf",
            mimeType: "application/pdf",
            sizeBytes: 8,
            created: Date(),
            createdBy: User(id: 2, username: "sam"),
        )

        let data = await viewModel.attachmentData(for: attachment)

        #expect(data == nil)
        #expect(toastPresenter.shownMessages.contains { $0.style == .error })
    }

    @Test
    func `delete attachment removes it optimistically`() async {
        let attachmentRepository = FakeTaskAttachmentRepository()
        let first = TaskAttachment(
            id: 1, taskID: 1, fileName: "a.pdf", mimeType: "application/pdf", sizeBytes: 1,
            created: Date(), createdBy: User(id: 2, username: "sam"),
        )
        let second = TaskAttachment(
            id: 2, taskID: 1, fileName: "b.png", mimeType: "image/png", sizeBytes: 1,
            created: Date(), createdBy: User(id: 2, username: "sam"),
        )
        attachmentRepository.attachments = [first, second]
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: attachmentRepository,
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )
        await viewModel.loadAttachments()

        await viewModel.deleteAttachment(first)

        #expect(viewModel.attachments.map(\.id) == [2])
        #expect(toastPresenter.shownMessages.contains { $0.style == .success })
    }

    @Test
    func `delete attachment rolls back and toasts on failure`() async {
        let attachmentRepository = FakeTaskAttachmentRepository()
        let attachment = TaskAttachment(
            id: 1, taskID: 1, fileName: "a.pdf", mimeType: "application/pdf", sizeBytes: 1,
            created: Date(), createdBy: User(id: 2, username: "sam"),
        )
        attachmentRepository.attachments = [attachment]
        attachmentRepository.deleteError = .network("offline")
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: attachmentRepository,
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )
        await viewModel.loadAttachments()

        await viewModel.deleteAttachment(attachment)

        #expect(viewModel.attachments.map(\.id) == [1])
        #expect(toastPresenter.shownMessages.contains { $0.style == .error })
    }

    @Test
    func `a slower in-flight load comments does not erase A comment posted after it`() async {
        // Reproduces the reported bug: comments occasionally don't show up
        // until the task is reopened. The screen's own initial
        // `loadComments()` is still in flight when the user posts a
        // comment; the post finishes first and should win.
        let commentRepository = FakeTaskCommentRepository()
        commentRepository.fetchCommentsDelay = .milliseconds(100)
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: commentRepository,
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        let loadTask = Task { await viewModel.loadComments() }
        try? await Task.sleep(for: .milliseconds(10))
        await viewModel.addComment("Sounds good")
        await loadTask.value

        #expect(viewModel.comments.map(\.comment) == ["Sounds good"])
    }

    @Test
    func `add comment appends the created comment`() async {
        let commentRepository = FakeTaskCommentRepository()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: commentRepository,
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        #expect(await (viewModel.addComment("Sounds good")))

        #expect(viewModel.comments.map(\.comment) == ["Sounds good"])
    }

    @Test
    func `add comment does nothing for blank text`() async {
        let commentRepository = FakeTaskCommentRepository()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: commentRepository,
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        #expect(await !(viewModel.addComment("   ")))

        #expect(viewModel.comments.isEmpty)
    }

    @Test
    func `add comment shows an error toast on failure`() async {
        let commentRepository = FakeTaskCommentRepository()
        commentRepository.addError = .network("offline")
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: commentRepository,
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )

        #expect(await !(viewModel.addComment("Sounds good")))

        #expect(viewModel.comments.isEmpty)
        #expect(toastPresenter.shownMessages.map(\.style) == [.error])
    }

    @Test
    func `delete comment removes it from the list`() async {
        let commentRepository = FakeTaskCommentRepository()
        let author = User(id: 1, username: "me")
        commentRepository.comments = [
            TaskComment(id: 1, comment: "Keep", author: author, created: Date(), updated: Date()),
            TaskComment(id: 2, comment: "Drop", author: author, created: Date(), updated: Date()),
        ]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: commentRepository,
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.loadComments()

        await viewModel.deleteComment(commentRepository.comments[1])

        #expect(viewModel.comments.map(\.id) == [1])
    }

    @Test
    func `delete comment restores the list and shows an error toast on failure`() async {
        let commentRepository = FakeTaskCommentRepository()
        commentRepository.deleteError = .network("offline")
        let author = User(id: 1, username: "me")
        let doomed = TaskComment(id: 2, comment: "Drop", author: author, created: Date(), updated: Date())
        commentRepository.comments = [
            TaskComment(id: 1, comment: "Keep", author: author, created: Date(), updated: Date()),
            doomed,
        ]
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: commentRepository,
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )
        await viewModel.loadComments()

        await viewModel.deleteComment(doomed)

        #expect(viewModel.comments.map(\.id) == [1, 2])
        #expect(toastPresenter.shownMessages.map(\.style) == [.error])
    }

    @Test
    func `edit comment replaces the comment with the server response`() async {
        let commentRepository = FakeTaskCommentRepository()
        let author = User(id: 1, username: "me")
        commentRepository.comments = [
            TaskComment(id: 1, comment: "Frist draft", author: author, created: Date(), updated: Date()),
        ]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: commentRepository,
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.loadComments()

        await viewModel.editComment(viewModel.comments[0], newText: "  First draft  ")

        #expect(viewModel.comments.map(\.comment) == ["First draft"])
    }

    @Test
    func `edit comment does nothing for blank text`() async {
        let commentRepository = FakeTaskCommentRepository()
        let author = User(id: 1, username: "me")
        commentRepository.comments = [
            TaskComment(id: 1, comment: "Original", author: author, created: Date(), updated: Date()),
        ]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: commentRepository,
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.loadComments()

        await viewModel.editComment(viewModel.comments[0], newText: "   ")

        #expect(viewModel.comments.map(\.comment) == ["Original"])
    }

    @Test
    func `edit comment keeps the original and reports the failure to the editor`() async {
        let commentRepository = FakeTaskCommentRepository()
        commentRepository.updateError = .network("offline")
        let author = User(id: 1, username: "me")
        commentRepository.comments = [
            TaskComment(id: 1, comment: "Original", author: author, created: Date(), updated: Date()),
        ]
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: commentRepository,
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )
        await viewModel.loadComments()

        let failure = await viewModel.editComment(viewModel.comments[0], newText: "Revised")

        #expect(viewModel.comments.map(\.comment) == ["Original"])
        #expect(failure != nil)
        #expect(toastPresenter.shownMessages.isEmpty)
    }

    @Test
    func `move updates the open detail and shows an informational success toast`() async {
        let repository = FakeTaskRepository()
        repository.tasks = [VikunjaTask(id: 1, title: "Write report", projectID: 1)]
        let toastPresenter = FakeToastPresenter()
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [Project(id: 1, title: "Work")]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: projectRepository,
            toastPresenter: toastPresenter,
        )

        let destination = Project(id: 2, title: "Personal")
        let succeeded = await viewModel.move(to: destination)

        #expect(succeeded)
        #expect(viewModel.task.id == 1)
        #expect(viewModel.task.projectID == destination.id)
        #expect(viewModel.project == destination)
        #expect(toastPresenter.shownMessages.last?.style == .success)
        #expect(toastPresenter.shownMessages.last?.action == nil)

        // A later sync can restore the original project if the move is rejected.
        await viewModel.load()
        #expect(viewModel.task.projectID == 1)
        #expect(viewModel.project.id == 1)
    }

    @Test(arguments: [false, true])
    func `move keeps the original detail on failure or cancellation`(cancelled: Bool) async {
        let repository = FakeTaskRepository()
        repository.tasks = [VikunjaTask(id: 1, title: "Write report", projectID: 1)]
        if cancelled {
            repository.beforeUpdateReturns = { throw CancellationError() }
        } else {
            repository.updateError = .network("offline")
        }
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )

        let succeeded = await viewModel.move(to: Project(id: 2, title: "Personal"))

        #expect(succeeded == false)
        #expect(viewModel.task.projectID == 1)
        #expect(viewModel.project.id == 1)
        #expect(toastPresenter.shownMessages.map(\.style) == (cancelled ? [] : [.error]))
    }

    @Test
    func `loadAllProjects populates the move-picker candidates`() async {
        let projectRepository = FakeProjectRepository()
        projectRepository.projects = [
            Project(id: 1, title: "Work"),
            Project(id: 2, title: "Personal"),
            Project(id: 3, title: "Client A", parentProjectID: 2),
        ]
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: projectRepository,
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.loadAllProjects()

        #expect(viewModel.allProjects.map(\.id) == [1, 2, 3])
    }

    @Test
    func `local reloads during and after deletion do not show missing task errors`() async {
        let repository = FakeTaskRepository()
        let task = VikunjaTask(id: 1, title: "Write report", projectID: 1)
        repository.tasks = [task]
        let comments = FakeTaskCommentRepository()
        let attachments = FakeTaskAttachmentRepository()
        let toast = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(), task: task,
            project: Project(id: 1, title: "Work"), repository: repository,
            labelRepository: FakeLabelRepository(), relationRepository: FakeTaskRelationRepository(),
            commentRepository: comments, attachmentRepository: attachments,
            projectRepository: FakeProjectRepository(), toastPresenter: toast,
        )
        await viewModel.load()
        await viewModel.loadComments()
        await viewModel.loadAttachments()
        comments.fetchError = .notFound
        attachments.fetchError = VikunjaError.notFound
        // Mimic the database observation firing before delete returns and the
        // view's task being cancelled only after the dismissal transition.
        repository.afterDelete = {
            await viewModel.load()
            await viewModel.loadComments()
            await viewModel.loadAttachments()
        }

        let succeeded = await viewModel.deleteTask()
        await viewModel.load()
        await viewModel.loadComments()
        await viewModel.loadAttachments()

        #expect(succeeded)
        #expect(toast.shownMessages.count == 1)
        #expect(toast.shownMessages.first?.style == .success)
        #expect(viewModel.loadState == .loaded)
    }

    @Test(arguments: [false, true])
    func `a read already in flight cannot update the detail after deletion`(fails: Bool) async {
        let repository = FakeTaskRepository()
        let task = VikunjaTask(id: 1, title: "Write report", projectID: 1)
        repository.tasks = [task]
        let toast = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(), task: task,
            project: Project(id: 1, title: "Work"), repository: repository,
            labelRepository: FakeLabelRepository(), relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(), attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(), toastPresenter: toast,
        )
        await viewModel.load()
        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        repository.fetchError = fails ? .notFound : nil
        repository.tasks[0].title = "Stale read"
        repository.beforeFetchTaskReturns = {
            started.continuation.yield(())
            for await _ in release.stream {
                break
            }
        }
        let pendingRead = Task { await viewModel.load() }
        for await _ in started.stream {
            break
        }

        let succeeded = await viewModel.deleteTask()
        release.continuation.yield(())
        await pendingRead.value
        started.continuation.finish()
        release.continuation.finish()

        #expect(viewModel.task == task)
        #expect(succeeded)
        #expect(toast.shownMessages.count == 1)
        #expect(toast.shownMessages.first?.style == .success)
    }

    @Test
    func `delete task shows A success toast`() async {
        let repository = FakeTaskRepository()
        repository.tasks = [VikunjaTask(id: 1, title: "Write report", projectID: 1)]
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )

        let succeeded = await viewModel.deleteTask()

        #expect(succeeded == true)
        #expect(toastPresenter.shownMessages.last?.style == .success)
    }

    @Test
    func `delete task shows an error toast on failure`() async {
        let repository = FakeTaskRepository()
        repository.tasks = [VikunjaTask(id: 1, title: "Write report", projectID: 1)]
        repository.deleteError = .network("offline")
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: repository,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )

        let succeeded = await viewModel.deleteTask()

        #expect(succeeded == false)
        #expect(toastPresenter.shownMessages.last?.style == .error)
        repository.tasks[0].title = "Still available"
        await viewModel.load()
        #expect(viewModel.task.title == "Still available")
        #expect(viewModel.loadState == .loaded)
    }

    @Test
    func `reminder delivery warning is nil when the task has no reminders`() {
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Write report", projectID: 1),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
            notificationSettingsStore: FakeNotificationSettingsStore(settings: NotificationSettings(isEnabled: false)),
            accountID: fakeAccountID,
        )

        #expect(viewModel.reminderDeliveryWarning == nil)
    }

    @Test
    func `reminder delivery warning is nil when notification dependencies are not provided`() {
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(
                id: 1, title: "Write report", projectID: 1,
                reminders: [TaskReminder(reminder: Date())],
            ),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        #expect(viewModel.reminderDeliveryWarning == nil)
    }

    @Test
    func `reminder delivery warning flags push disabled before checking webhook events`() {
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(
                id: 1, title: "Write report", projectID: 1,
                reminders: [TaskReminder(reminder: Date())],
            ),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
            notificationSettingsStore: FakeNotificationSettingsStore(
                settings: NotificationSettings(isEnabled: false, projectEvents: [1: [.taskReminderFired]]),
            ),
            accountID: fakeAccountID,
        )

        #expect(viewModel.reminderDeliveryWarning == .pushDisabled)
    }

    @Test
    func `reminder delivery warning flags an unsubscribed project when push is on`() {
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(
                id: 1, title: "Write report", projectID: 1,
                reminders: [TaskReminder(reminder: Date())],
            ),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
            notificationSettingsStore: FakeNotificationSettingsStore(settings: NotificationSettings(isEnabled: true)),
            accountID: fakeAccountID,
        )

        #expect(viewModel.reminderDeliveryWarning == .eventNotSubscribed)
    }

    @Test
    func `reminder delivery warning is nil when the project webhook is subscribed`() {
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(
                id: 1, title: "Write report", projectID: 1,
                reminders: [TaskReminder(reminder: Date())],
            ),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
            notificationSettingsStore: FakeNotificationSettingsStore(
                settings: NotificationSettings(isEnabled: true, projectEvents: [1: [.taskReminderFired]]),
            ),
            accountID: fakeAccountID,
        )

        #expect(viewModel.reminderDeliveryWarning == nil)
    }

    @Test
    func `reminder delivery warning is nil when only the user level webhook is subscribed`() {
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(
                id: 1, title: "Write report", projectID: 1,
                reminders: [TaskReminder(reminder: Date())],
            ),
            project: Project(id: 1, title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
            notificationSettingsStore: FakeNotificationSettingsStore(
                settings: NotificationSettings(isEnabled: true, userLevelEvents: [.taskReminderFired]),
            ),
            accountID: fakeAccountID,
        )

        #expect(viewModel.reminderDeliveryWarning == nil)
    }

    // MARK: - A task created offline, not yet synced

    // Regression tests: a task created offline (`.local` id, not yet
    // synced) has no sub-resources on the server yet - every write below
    // used to crash on that missing id instead of degrading gracefully.

    @Test
    func `loading comments or attachments for an unsynced task leaves them empty rather than erroring`() async {
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: .local(UUID()), title: "Write report", projectID: .local(UUID())),
            project: Project(id: .local(UUID()), title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.loadComments()
        await viewModel.loadAttachments()

        #expect(viewModel.comments.isEmpty)
        #expect(viewModel.commentsLoadState == .loaded)
        #expect(viewModel.attachments.isEmpty)
        #expect(viewModel.attachmentsLoadState == .loaded)
    }

    @Test
    func `adding a comment to an unsynced task queues it locally instead of being blocked`() async {
        // Comments now go through `OfflineTaskCommentRepository`, which keys
        // its rows on the task's local id, so an unsynced task is no longer a
        // reason to bail out with the old "hasn't synced yet" toast.
        let toastPresenter = FakeToastPresenter()
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: .local(UUID()), title: "Write report", projectID: .local(UUID())),
            project: Project(id: .local(UUID()), title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: toastPresenter,
        )

        await viewModel.addComment("Looks good")

        #expect(viewModel.comments.map(\.comment) == ["Looks good"])
        #expect(toastPresenter.shownMessages.isEmpty)
    }

    @Test
    func `toggling a label on an unsynced task queues the attach instead of crashing`() async {
        // VIKU-134: labels-on-task now queue through `OfflineLabelRepository`
        // against the task's local row, so it no longer needs to be synced
        // first - this replaces the earlier toast-and-bail workaround.
        let labelRepository = FakeLabelRepository()
        let task = VikunjaTask(id: .local(UUID()), title: "Write report", projectID: .local(UUID()))
        let viewModel = TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: task,
            project: Project(id: .local(UUID()), title: "Work"),
            repository: FakeTaskRepository(),
            labelRepository: labelRepository,
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(),
            attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(),
            toastPresenter: FakeToastPresenter(),
        )

        await viewModel.toggleLabel(Label(id: 1, title: "Urgent", hexColor: "ff0000"))

        #expect(viewModel.task.labels == [Label(id: 1, title: "Urgent", hexColor: "ff0000")])
        #expect(labelRepository.addedLabelIDs.map(\.taskID) == [task.id])
    }
}

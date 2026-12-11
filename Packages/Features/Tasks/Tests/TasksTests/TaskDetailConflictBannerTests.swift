import Foundation
@testable import Tasks
import Testing
import VikunjaCore

@MainActor
struct TaskDetailConflictBannerTests {
    private struct Failure: Error {}

    private static func values(title: String, description: String = "") -> TaskConflictValues {
        TaskConflictValues(
            title: title, description: description, isDone: false, dueDate: nil, priority: .unset,
            project: TaskConflictProject(id: .remote(1), title: "Inbox"), reminders: [],
        )
    }

    private static func reference(_ changes: [TaskConflictField: TaskConflictFieldChange]) -> TaskConflictReference {
        TaskConflictReference(
            operationID: 7,
            conflict: TaskConflict(
                taskID: .remote(1),
                base: values(title: "Original", description: "A"),
                local: values(title: "Mine", description: "B"),
                server: values(title: "Theirs", description: "C"),
                changes: changes,
            ),
        )
    }

    private func makeViewModel(_ resolver: FakeTaskConflictResolver?) -> TaskDetailViewModel {
        TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Report", projectID: 1),
            project: Project(id: 1, title: "Work"), repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(), relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(), attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(), toastPresenter: FakeToastPresenter(),
            conflictResolver: resolver,
        )
    }

    @Test
    func `follows the task's conflict until it is resolved`() async {
        let resolver = FakeTaskConflictResolver()
        let viewModel = makeViewModel(resolver)
        let reference = Self.reference([.title: .conflict])
        resolver.observed.continuation.yield(reference)
        resolver.observed.continuation.yield(nil)
        resolver.observed.continuation.finish()

        await viewModel.observeConflict()

        #expect(viewModel.conflict == nil)
    }

    @Test
    func `keeps the latest conflict the observation reported`() async {
        let resolver = FakeTaskConflictResolver()
        let viewModel = makeViewModel(resolver)
        let reference = Self.reference([.title: .conflict])
        resolver.observed.continuation.yield(reference)
        resolver.observed.continuation.finish()

        await viewModel.observeConflict()

        #expect(viewModel.conflict == reference)
    }

    @Test
    func `hides the banner when the observation fails`() async {
        let resolver = FakeTaskConflictResolver()
        let viewModel = makeViewModel(resolver)
        resolver.observed.continuation.yield(Self.reference([.title: .conflict]))
        resolver.observed.continuation.finish(throwing: Failure())

        await viewModel.observeConflict()

        #expect(viewModel.conflict == nil)
    }

    @Test
    func `without a resolver there is never a banner`() async {
        let viewModel = makeViewModel(nil)
        await viewModel.observeConflict()
        #expect(viewModel.conflict == nil)
        #expect(viewModel.conflictSummary == nil)
    }

    @Test
    func `summary lists only the fields that need a decision`() {
        let viewModel = makeViewModel(nil)
        viewModel.conflict = Self.reference([.title: .conflict, .description: .conflict, .priority: .server])
        #expect(viewModel.conflictSummary == "Changed the title and the description")

        viewModel.conflict = Self.reference([.title: .conflict, .priority: .local])
        #expect(viewModel.conflictSummary == "Changed the title")
    }
}

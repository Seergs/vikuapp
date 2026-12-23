@testable import Tasks
import Testing
import VikunjaCore

@MainActor
struct QuickAddRelatedTaskTests {
    private struct Fixture {
        let viewModel: QuickAddTaskViewModel
        let relations = FakeTaskRelationRepository()
        let toasts = FakeToastPresenter()

        @MainActor
        init(kind: RelationKind) {
            let projects = FakeProjectRepository()
            projects.projects = [Project(id: 4, title: "Work")]
            self.viewModel = QuickAddTaskViewModel(
                preselectedProjectID: 4,
                taskRepository: FakeTaskRepository(),
                projectRepository: projects,
                toastPresenter: toasts,
                relationContext: QuickAddRelationContext(kind: kind, parentTaskTitle: "Write report"),
                onTaskCreated: QuickAddRelationContext.linkCreatedTask(
                    to: 1, kind: kind, relationRepository: relations,
                ),
            )
            viewModel.input = "Buy milk"
        }
    }

    @Test(arguments: [RelationKind.subtask, .blocking, .related])
    func `saving links the new task to the original one with the selected kind`(kind: RelationKind) async throws {
        let fixture = Fixture(kind: kind)
        await fixture.viewModel.load()

        let created = try #require(await fixture.viewModel.save())

        #expect(created.title == "Buy milk")
        #expect(created.projectID == 4)
        let relation = try #require(fixture.relations.addedRelations.first)
        #expect(fixture.relations.addedRelations.count == 1)
        #expect(relation.kind == kind)
        #expect(relation.taskID == 1)
        #expect(relation.otherTaskID == created.id)
        #expect(fixture.toasts.shownMessages.map(\.message) == ["Task created in Work and linked"])
    }

    @Test
    func `a failed link keeps the created task and says it was not linked`() async {
        let fixture = Fixture(kind: .subtask)
        fixture.relations.addError = .notFound
        await fixture.viewModel.load()

        let created = await fixture.viewModel.save()

        #expect(created != nil)
        #expect(fixture.toasts.shownMessages.map(\.message) == ["Task created in Work, but couldn't be linked"])
        #expect(fixture.toasts.shownMessages.map(\.style) == [.error])
    }

    @Test
    func `opening the composer without saving creates and links nothing`() async {
        let fixture = Fixture(kind: .subtask)

        await fixture.viewModel.load()

        #expect(fixture.relations.addedRelations.isEmpty)
        #expect(fixture.toasts.shownMessages.isEmpty)
    }
}

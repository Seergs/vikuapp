import Foundation
@testable import Tasks
import Testing
import VikunjaCore

@MainActor
struct CommentConflictResolutionTests {
    private struct Failure: Error {}

    private static func conflict(
        server: TaskCommentConflict.ServerVersion = .text("Theirs"),
    ) -> TaskCommentConflict {
        TaskCommentConflict(taskID: .remote(1), commentID: .remote(5), base: "Original", local: "Mine", server: server)
    }

    private func makeViewModel(
        _ resolver: FakeTaskCommentConflictResolver, toasts: FakeToastPresenter = FakeToastPresenter(),
    ) -> CommentConflictResolutionViewModel {
        CommentConflictResolutionViewModel(operationID: 7, resolver: resolver, toastPresenter: toasts)
    }

    @Test(arguments: [TaskConflictSide.local, .server])
    func `saves the chosen version`(side: TaskConflictSide) async {
        let resolver = FakeTaskCommentConflictResolver()
        resolver.cached = Self.conflict()
        resolver.refreshed = .success(Self.conflict())
        let viewModel = makeViewModel(resolver)
        await viewModel.load()
        #expect(!viewModel.canSave)

        viewModel.choose(side)
        await viewModel.save()

        #expect(resolver.resolved.map(\.side) == [side])
        #expect(viewModel.phase == .finished)
    }

    @Test
    func `a server version that changed while saving asks again`() async {
        let resolver = FakeTaskCommentConflictResolver()
        resolver.cached = Self.conflict()
        resolver.refreshed = .success(Self.conflict())
        let newest = Self.conflict(server: .text("Newest"))
        resolver.resolveResult = .success(newest)
        let viewModel = makeViewModel(resolver)
        await viewModel.load()

        viewModel.choose(.server)
        await viewModel.save()

        #expect(viewModel.conflict == newest)
        #expect(viewModel.choice == nil)
        #expect(!viewModel.canSave)
    }

    @Test
    func `offline still allows choosing against the last known server text`() async {
        let resolver = FakeTaskCommentConflictResolver()
        resolver.cached = Self.conflict()
        resolver.refreshed = .failure(VikunjaError.offline)
        let viewModel = makeViewModel(resolver)

        await viewModel.load()
        viewModel.choose(.local)

        #expect(viewModel.serverCheck == .offline)
        #expect(viewModel.canSave)
    }

    @Test
    func `a comment deleted on the server can only be discarded`() async {
        let resolver = FakeTaskCommentConflictResolver()
        resolver.cached = Self.conflict()
        resolver.refreshed = .success(Self.conflict(server: .deleted))
        let viewModel = makeViewModel(resolver)
        await viewModel.load()

        viewModel.choose(.local)
        await viewModel.save()
        #expect(resolver.resolved.isEmpty)

        await viewModel.discardText()
        #expect(resolver.resolved.map(\.side) == [.server])
        #expect(viewModel.phase == .finished)
    }

    @Test
    func `a failed save keeps the sheet and the choice`() async {
        let resolver = FakeTaskCommentConflictResolver()
        resolver.cached = Self.conflict()
        resolver.refreshed = .success(Self.conflict())
        resolver.resolveResult = .failure(Failure())
        let toasts = FakeToastPresenter()
        let viewModel = makeViewModel(resolver, toasts: toasts)
        await viewModel.load()

        viewModel.choose(.local)
        await viewModel.save()

        #expect(viewModel.choice == .local)
        #expect(viewModel.canSave)
        #expect(toasts.shownMessages.map(\.style) == [.error])
    }

    private func makeDetail(
        _ resolver: FakeTaskCommentConflictResolver?, comments: FakeTaskCommentRepository = FakeTaskCommentRepository(),
    ) -> TaskDetailViewModel {
        TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Report", projectID: 1),
            project: Project(id: 1, title: "Work"), repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(), relationRepository: FakeTaskRelationRepository(),
            commentRepository: comments, attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(), toastPresenter: FakeToastPresenter(),
            commentConflictResolver: resolver,
        )
    }

    @Test(arguments: [false, true])
    func `task detail follows its comment conflicts`(fails: Bool) async {
        let resolver = FakeTaskCommentConflictResolver()
        let viewModel = makeDetail(resolver)
        let reference = TaskCommentConflictReference(operationID: 7, conflict: Self.conflict())
        resolver.observed.continuation.yield([reference])
        resolver.observed.continuation.finish(throwing: fails ? Failure() : nil)

        await viewModel.observeCommentConflicts()

        #expect(viewModel.commentConflicts == (fails ? [:] : [.remote(5): reference]))
    }

    @Test
    func `editing a comment that is gone tells the editor to keep the text`() async {
        let viewModel = makeDetail(nil)
        let gone = TaskComment(
            id: .remote(5), comment: "Original", author: User(id: 1, username: "me"), created: Date(), updated: Date(),
        )
        #expect(await viewModel.editComment(gone, newText: "Mine") != nil)
    }
}

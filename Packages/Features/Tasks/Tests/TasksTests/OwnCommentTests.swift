import Foundation
@testable import Tasks
import Testing
import VikunjaCore

@MainActor
struct OwnCommentTests {
    private func makeViewModel(currentUserID: Int?) -> TaskDetailViewModel {
        TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(id: 1, title: "Task", projectID: 1),
            project: Project(id: 1, title: "Work"), repository: FakeTaskRepository(),
            labelRepository: FakeLabelRepository(), relationRepository: FakeTaskRelationRepository(),
            commentRepository: FakeTaskCommentRepository(), attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(), toastPresenter: FakeToastPresenter(),
            currentUserID: currentUserID,
        )
    }

    private func comment(authorID: Int) -> TaskComment {
        TaskComment(
            id: 1, comment: "Hello", author: User(id: authorID, username: "alex"), created: Date(), updated: Date(),
        )
    }

    @Test func `only comments by the signed-in user are their own`() {
        let model = makeViewModel(currentUserID: 7)
        #expect(model.isOwnComment(comment(authorID: 7)))
        #expect(!model.isOwnComment(comment(authorID: 8)))
    }

    @Test func `no comment is treated as own while the signed-in user is unknown`() {
        #expect(!makeViewModel(currentUserID: nil).isOwnComment(comment(authorID: 7)))
    }
}

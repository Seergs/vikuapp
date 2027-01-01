import Foundation
@testable import Tasks
import Testing
import VikuDesignSystem
import VikunjaCore

@MainActor
struct TaskLinksTests {
    private final class FakeLinkedTaskRepository: LinkedTaskRepositoryProtocol, @unchecked Sendable {
        var tasks: [Int: LinkedTask] = [:]
        var error: VikunjaError?
        private(set) var reads: [Set<Int>] = []

        func linkedTasks(ids: Set<Int>) async throws -> [Int: LinkedTask] {
            reads.append(ids)
            if let error {
                throw error
            }
            return tasks.filter { ids.contains($0.key) }
        }
    }

    private final class FakeFrontendURL: FrontendURLProviding {
        var cachedFrontendURL: URL?
        var reported: URL?
        private(set) var refreshCount = 0

        func refreshFrontendURL() async -> URL? {
            refreshCount += 1
            cachedFrontendURL = reported ?? cachedFrontendURL
            return cachedFrontendURL
        }
    }

    private static let href = "https://tasks.example.com/tasks/12"
    private static let webHref = "https://web.example.com/tasks/12"
    private static let linked = LinkedTask(id: 12, identifier: "VIKU-3", title: "Ship it", isDone: true, projectID: 1)

    private let repository = FakeTaskRepository()
    private let comments = FakeTaskCommentRepository()
    private let linkedTasks = FakeLinkedTaskRepository()
    private let frontendURL = FakeFrontendURL()

    private func makeViewModel(linkingTo href: String) -> TaskDetailViewModel {
        linkedTasks.tasks = [12: Self.linked]
        return TaskDetailViewModel(
            syncTrigger: TestScreenSync(), localData: TestScreenSync(),
            task: VikunjaTask(
                id: 1, title: "Report", description: #"<p><a href="\#(href)">\#(href)</a></p>"#, projectID: 1,
            ),
            project: Project(id: 1, title: "Work"), repository: repository,
            labelRepository: FakeLabelRepository(), relationRepository: FakeTaskRelationRepository(),
            commentRepository: comments, attachmentRepository: FakeTaskAttachmentRepository(),
            projectRepository: FakeProjectRepository(), toastPresenter: FakeToastPresenter(),
            instanceURL: URL(string: "https://tasks.example.com"),
            linkedTaskRepository: linkedTasks, frontendURLProvider: frontendURL,
        )
    }

    @Test
    func `names a linked task and opens it in the app`() async throws {
        let viewModel = makeViewModel(linkingTo: Self.href)
        repository.tasks = [VikunjaTask(id: 12, title: "Ship it", projectID: 1)]

        await viewModel.refreshTaskLinks()

        #expect(viewModel.taskLinks == [
            Self.href: RichTextTaskLink(identifier: "VIKU-3", title: "Ship it", isDone: true),
        ])
        let url = try #require(URL(string: Self.href))
        let linked = try #require(viewModel.linkedTask(at: url))
        #expect(await viewModel.loadLinkedTask(linked)?.0.id == 12)
        #expect(frontendURL.refreshCount == 0)
    }

    @Test
    func `a task that isn't on this device keeps its plain link`() async throws {
        let viewModel = makeViewModel(linkingTo: Self.href)
        linkedTasks.tasks = [:]

        await viewModel.refreshTaskLinks()

        #expect(viewModel.taskLinks.isEmpty)
        let url = try #require(URL(string: Self.href))
        #expect(viewModel.linkedTask(at: url) == nil)
    }

    @Test
    func `follows changes to the linked task and survives a failed read`() async {
        let viewModel = makeViewModel(linkingTo: Self.href)
        await viewModel.refreshTaskLinks()

        linkedTasks.tasks[12]?.isDone = false
        await viewModel.refreshTaskLinks()
        #expect(viewModel.taskLinks[Self.href]?.isDone == false)

        linkedTasks.error = .offline
        await viewModel.refreshTaskLinks()
        #expect(viewModel.taskLinks[Self.href]?.title == "Ship it")
    }

    @Test
    func `asks the server for its web address when a link's server is unknown`() async {
        let viewModel = makeViewModel(linkingTo: Self.webHref)
        frontendURL.reported = URL(string: "https://web.example.com/")

        await viewModel.refreshTaskLinks()

        #expect(viewModel.taskLinks[Self.webHref]?.title == "Ship it")
        #expect(frontendURL.refreshCount == 1)
    }

    @Test
    func `a task on another server stays a plain link`() async {
        let viewModel = makeViewModel(linkingTo: "https://elsewhere.example.com/tasks/12")
        frontendURL.reported = URL(string: "https://web.example.com/")

        await viewModel.refreshTaskLinks()

        #expect(viewModel.taskLinks.isEmpty)
    }

    @Test
    func `names tasks linked from comments`() async {
        let viewModel = makeViewModel(linkingTo: "https://vikunja.io")
        #expect(viewModel.taskLinkSources.isEmpty)
        comments.comments = [TaskComment(
            id: 1, comment: #"<p>See <a href="\#(Self.href)">this one</a></p>"#,
            author: User(id: 1, username: "alex"), created: .distantPast, updated: .distantPast,
        )]

        await viewModel.loadComments()
        await viewModel.refreshTaskLinks()

        // Custom text still opens in the app.
        #expect(viewModel.taskLinks[Self.href]?.title == "Ship it")
    }
}

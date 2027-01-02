import Foundation
@testable import Tasks
import Testing
import VikunjaCore

@MainActor
struct TaskLinkPickerViewModelTests {
    private final class FakeFrontendURL: FrontendURLProviding {
        var cachedFrontendURL: URL?

        func refreshFrontendURL() async -> URL? {
            cachedFrontendURL
        }
    }

    private static let task = VikunjaTask(id: 1, title: "Report", projectID: 1)

    private let repository = FakeTaskRepository()
    private let projects = FakeProjectRepository()
    private let frontendURL = FakeFrontendURL()

    private func makeViewModel(instanceURL: String = "https://tasks.example.com") -> TaskLinkPickerViewModel {
        TaskLinkPickerViewModel(
            task: Self.task, project: Project(id: 1, title: "Work"), repository: repository,
            projectRepository: projects, instanceURL: URL(string: instanceURL), frontendURLProvider: frontendURL,
        )
    }

    @Test
    func `suggests the project's other tasks with open ones first`() async {
        let viewModel = makeViewModel()
        #expect(viewModel.emptyMessage == nil)
        repository.tasks = [
            Self.task,
            VikunjaTask(id: 2, title: "Done", isDone: true, projectID: 1),
            VikunjaTask(id: 3, title: "Open", projectID: 1),
            VikunjaTask(id: 4, title: "Elsewhere", projectID: 2),
        ]

        await viewModel.search(" ")

        #expect(viewModel.results.map(\.id) == [3, 2])
    }

    @Test
    func `finds tasks in every project and names their project`() async {
        let viewModel = makeViewModel()
        let found = VikunjaTask(id: 4, title: "Elsewhere", projectID: 2)
        repository.searchResults = [Self.task, found]
        projects.projects = [Project(id: 2, title: "Home")]

        await viewModel.loadProjects()
        await viewModel.search("else")

        #expect(viewModel.results == [found])
        #expect(viewModel.projectTitle(for: found) == "Home")
        #expect(viewModel.projectTitle(for: Self.task) == "Work")
    }

    @Test
    func `a failed search is explained and the next one recovers`() async {
        let viewModel = makeViewModel()
        repository.searchError = .offline
        await viewModel.search("else")
        #expect(viewModel.results.isEmpty)
        let failure = viewModel.emptyMessage
        #expect(failure != nil)

        repository.searchError = nil
        repository.searchResults = []
        await viewModel.search("else")
        #expect(viewModel.emptyMessage != nil)
        #expect(viewModel.emptyMessage != failure)
    }

    @Test
    func `links use the server's web address and fall back to the instance's`() {
        let viewModel = makeViewModel()
        let target = VikunjaTask(id: 4, title: "Target", projectID: 1)
        #expect(viewModel.link(to: target) == "https://tasks.example.com/tasks/4")

        frontendURL.cachedFrontendURL = URL(string: "https://web.example.com/vikunja/")
        #expect(viewModel.link(to: target) == "https://web.example.com/vikunja/tasks/4")
    }

    @Test
    func `a task that hasn't synced has no link`() {
        let unsynced = VikunjaTask(id: .local(UUID()), title: "New", projectID: 1)
        #expect(makeViewModel().link(to: unsynced) == nil)
    }
}

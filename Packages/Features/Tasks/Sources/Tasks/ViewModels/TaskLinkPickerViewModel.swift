import Foundation
import Observation
import VikunjaCore
import VikuUI

/// Finds the task a description links to. Searches only what's on this device,
/// so it works offline.
@MainActor
@Observable
final class TaskLinkPickerViewModel {
    private(set) var results: [VikunjaTask] = []
    /// What to show without results. `nil` until the first search finishes.
    private(set) var emptyMessage: String?
    private var projectTitles: [EntityID: String]

    private let task: VikunjaTask
    private let repository: TaskRepositoryProtocol
    private let projectRepository: ProjectRepositoryProtocol
    private let instanceURL: URL?
    private let frontendURLProvider: FrontendURLProviding?
    /// Keeps a slower, earlier search from replacing a newer one.
    @ObservationIgnored private var searchToken = 0

    init(
        task: VikunjaTask,
        project: Project,
        repository: TaskRepositoryProtocol,
        projectRepository: ProjectRepositoryProtocol,
        instanceURL: URL?,
        frontendURLProvider: FrontendURLProviding?,
    ) {
        self.task = task
        self.projectTitles = [project.id: project.title]
        self.repository = repository
        self.projectRepository = projectRepository
        self.instanceURL = instanceURL
        self.frontendURLProvider = frontendURLProvider
    }

    func projectTitle(for task: VikunjaTask) -> String? {
        projectTitles[task.projectID]
    }

    func loadProjects() async {
        guard let projects = try? await projectRepository.fetchProjects().realProjectsOnly() else { return }
        for project in projects {
            projectTitles[project.id] = project.title
        }
    }

    /// Learns the server's web address, which new links are written with.
    func refreshFrontendURL() async {
        _ = await frontendURLProvider?.refreshFrontendURL()
    }

    /// Searches every project. An empty query suggests the other tasks in this
    /// task's project, where most links lead.
    func search(_ query: String) async {
        searchToken += 1
        let token = searchToken
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let found = text.isEmpty
                ? try await repository.fetchTasks(projectID: task.projectID)
                : try await repository.searchTasks(query: text)
            guard token == searchToken, !Task.isCancelled else { return }
            results = found.filter { $0.id != task.id }.openTasksFirst
            emptyMessage = text.isEmpty
                ? String(localized: "No other tasks in this project", bundle: .module)
                : String(localized: "No results", bundle: .module)
        } catch {
            guard token == searchToken, !Task.isCancelled else { return }
            results = []
            emptyMessage = String(localized: "Couldn't search your tasks. Try again.", bundle: .module)
        }
    }

    /// The address that opens `task` on the web, or `nil` until it syncs and
    /// the server gives it an id.
    func link(to task: VikunjaTask) -> String? {
        guard let id = task.id.remoteValue else { return nil }
        return [frontendURLProvider?.cachedFrontendURL, instanceURL].lazy
            .compactMap(\.self)
            .compactMap { TaskLinkParser.link(toTaskID: id, on: $0) }
            .first
    }
}

extension TaskDetailViewModel {
    /// `nil` when the instance's address isn't known, so no link could be written.
    func makeTaskLinkPickerViewModel() -> TaskLinkPickerViewModel? {
        guard instanceURL != nil || frontendURLProvider?.cachedFrontendURL != nil else { return nil }
        return TaskLinkPickerViewModel(
            task: task, project: project, repository: repository, projectRepository: projectRepository,
            instanceURL: instanceURL, frontendURLProvider: frontendURLProvider,
        )
    }
}

import Foundation
import VikuDesignSystem
import VikunjaCore

extension TaskDetailViewModel {
    /// The description and comments that may link to a task. The view reads
    /// the links again whenever these change.
    var taskLinkSources: [String] {
        ([task.description ?? ""] + comments.map(\.comment)).filter { $0.contains("/tasks/") }
    }

    /// Looks up the tasks linked from the description and comments, so they
    /// show by name. Reads only what's on this device: a task that isn't
    /// available keeps its plain link.
    func refreshTaskLinks() async {
        guard let linkedTaskRepository else { return }
        taskLinksReadToken += 1
        let token = taskLinksReadToken
        let targets = taskLinkSources.reduce(into: Set<String>()) { targets, html in
            targets.formUnion(RichText.linkTargets(in: RichText.parse(html)).filter(TaskLinkParser.looksLikeTaskLink))
        }

        await readTaskLinks(targets, from: linkedTaskRepository, token: token)
        // The server may have a web address this device doesn't know yet.
        guard !Task.isCancelled, let frontendURLProvider,
              targets.contains(where: { taskLinkParser.taskID(in: $0) == nil })
        else { return }
        let known = frontendURLProvider.cachedFrontendURL
        guard await frontendURLProvider.refreshFrontendURL() != known else { return }
        await readTaskLinks(targets, from: linkedTaskRepository, token: token)
    }

    private func readTaskLinks(
        _ targets: Set<String>, from repository: LinkedTaskRepositoryProtocol, token: Int,
    ) async {
        let parser = taskLinkParser
        let idsByTarget = targets.reduce(into: [String: Int]()) { $0[$1] = parser.taskID(in: $1) }
        // A failed read keeps the last known names.
        guard let tasks = try? await repository.linkedTasks(ids: Set(idsByTarget.values)),
              !Task.isCancelled, token == taskLinksReadToken
        else { return }
        let links = idsByTarget.compactMapValues { tasks[$0] }
        if links != linkedTasks {
            linkedTasks = links
        }
    }

    private var taskLinkParser: TaskLinkParser {
        TaskLinkParser(baseURLs: [instanceURL, frontendURLProvider?.cachedFrontendURL].compactMap(\.self))
    }

    /// What `RichTextView` shows in place of each task's URL.
    var taskLinks: [String: RichTextTaskLink] {
        linkedTasks.mapValues { RichTextTaskLink(identifier: $0.identifier, title: $0.title, isDone: $0.isDone) }
    }

    /// The task `url` opens inside the app, or `nil` to open it as a web page.
    func linkedTask(at url: URL) -> LinkedTask? {
        guard let id = taskLinkParser.taskID(in: url.absoluteString) else { return nil }
        return linkedTasks.values.first { $0.id == .remote(id) }
    }

    func loadLinkedTask(_ linked: LinkedTask) async -> (VikunjaTask, Project)? {
        await loadRelatedTask(TaskRelation(
            id: linked.id, title: linked.title, isDone: linked.isDone, projectID: linked.projectID,
        ))
    }
}

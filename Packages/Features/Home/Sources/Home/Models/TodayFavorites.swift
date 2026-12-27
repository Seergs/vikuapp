import Foundation
import VikunjaCore

struct TodayFavorites {
    private static let collapsedLimit = 3

    let tasks: [VikunjaTask]
    let matchingTasks: [VikunjaTask]
    let visibleTasks: [VikunjaTask]

    var canExpand: Bool {
        tasks.count > Self.collapsedLimit
    }

    var hiddenCount: Int {
        matchingTasks.count - visibleTasks.count
    }

    init(pendingTasks: [VikunjaTask], sort: TaskSort, now: Date, searchText: String, isExpanded: Bool) {
        let groups = sort.pendingGroups(from: pendingTasks, now: now)
        self.tasks = groups.overdue + groups.pending
        self.matchingTasks = searchText.isEmpty
            ? tasks : tasks.filter { $0.title.localizedStandardContains(searchText) }
        self.visibleTasks = isExpanded || !searchText.isEmpty
            ? matchingTasks : Array(matchingTasks.prefix(Self.collapsedLimit))
    }

    func excluding(from digest: TodayDigest) -> TodayDigest {
        guard !tasks.isEmpty else { return digest }
        let ids = Set(tasks.map(\.id))
        return TodayDigest(
            overdue: digest.overdue.filter { !ids.contains($0.id) },
            today: digest.today.filter { !ids.contains($0.id) },
            upcoming: digest.upcoming.filter { !ids.contains($0.id) },
        )
    }
}

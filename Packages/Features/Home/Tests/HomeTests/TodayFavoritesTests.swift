import Foundation
@testable import Home
import Testing
import VikunjaCore

struct TodayFavoritesTests {
    private let now = Date(timeIntervalSince1970: 1_768_478_400)

    @Test func `collapsed favorites hide all matching copies from dated lists`() {
        let favorites = [
            VikunjaTask(id: 1, title: "A", projectID: 1),
            VikunjaTask(id: 2, title: "B", projectID: 1),
            VikunjaTask(id: 3, title: "C", projectID: 1),
            VikunjaTask(id: 4, title: "D", dueDate: now, projectID: 1),
        ]
        let regular = VikunjaTask(id: 5, title: "Regular", dueDate: now, projectID: 1)
        let digest = TodayDigest(tasks: favorites + [regular], now: now, calendar: Calendar(identifier: .gregorian))
        let sort = TaskSort(field: .title, direction: .ascending)

        let collapsed = TodayFavorites(pendingTasks: favorites, sort: sort, now: now, searchText: "", isExpanded: false)
        #expect(collapsed.visibleTasks.map(\.id) == [1, 2, 3])
        #expect(collapsed.hiddenCount == 1)
        #expect(collapsed.excluding(from: digest).today == [regular])

        let expanded = TodayFavorites(pendingTasks: favorites, sort: sort, now: now, searchText: "", isExpanded: true)
        #expect(expanded.visibleTasks.map(\.id) == [1, 2, 3, 4])
        #expect(expanded.excluding(from: digest).today == [regular])

        let hidden = TodayFavorites(pendingTasks: [], sort: sort, now: now, searchText: "", isExpanded: false)
        #expect(hidden.excluding(from: digest).today == [favorites[3], regular])
    }

    @Test func `favorites use the project list order and search exposes every match`() {
        let favorites = [
            VikunjaTask(id: 1, title: "Pick a topic", projectID: 1),
            VikunjaTask(id: 2, title: "Pick a time", projectID: 1),
            VikunjaTask(id: 3, title: "Pick a space", dueDate: now.addingTimeInterval(-60), projectID: 1),
            VikunjaTask(id: 4, title: "Pick a guest", dueDate: now.addingTimeInterval(60), projectID: 1),
            VikunjaTask(id: 5, title: "Send the invite", projectID: 1),
        ]
        let search = TodayFavorites(
            pendingTasks: favorites,
            sort: TaskSort(field: .title, direction: .descending),
            now: now,
            searchText: "pick",
            isExpanded: false,
        )

        #expect(search.visibleTasks.map(\.id) == [3, 1, 2, 4])
        #expect(search.hiddenCount == 0)
    }
}

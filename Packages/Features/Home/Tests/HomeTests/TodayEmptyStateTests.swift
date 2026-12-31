@testable import Home
import Testing
import VikunjaCore

struct TodayEmptyStateTests {
    private static func digest(upcoming: [VikunjaTask] = []) -> TodayDigest {
        TodayDigest(overdue: [], today: [], upcoming: upcoming)
    }

    @Test(arguments: [
        (TodayFilter.all, TodayEmptyState.nothingScheduled),
        (.overdue, .nothingOverdue),
        (.today, .todayClear(upcomingCount: 0)),
        (.upcoming, .upcomingClear),
    ])
    func `each filter has its own empty state`(filter: TodayFilter, expected: TodayEmptyState) {
        #expect(TodayEmptyState(filter: filter, digest: Self.digest(), isSearching: false) == expected)
    }

    @Test
    func `today counts only the upcoming tasks still pending`() {
        let digest = Self.digest(upcoming: [
            VikunjaTask(id: 1, title: "Pending", projectID: 1),
            VikunjaTask(id: 2, title: "Done", isDone: true, projectID: 1),
            VikunjaTask(id: 3, title: "Also pending", projectID: 1),
        ])

        let state = TodayEmptyState(filter: .today, digest: digest, isSearching: false)

        #expect(state == .todayClear(upcomingCount: 2))
    }

    @Test(arguments: TodayFilter.allCases)
    func `a search without matches never claims the schedule is clear`(filter: TodayFilter) {
        #expect(TodayEmptyState(filter: filter, digest: Self.digest(), isSearching: true) == .noSearchResults)
    }
}

import Foundation
import Testing
@testable import VikunjaCore

struct TodayDigestTests {
    private static let calendar = Calendar.current
    /// Anchored to noon today rather than `Date()` directly: several cases
    /// below add a couple of hours to `now` to stay "later today", which
    /// would cross into tomorrow (and flip bucket) if the suite happened to
    /// run late at night.
    private static let now = calendar.date(
        bySettingHour: 12, minute: 0, second: 0, of: Date(),
    ) ?? Date()
    private static let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: now) ?? now
    private static let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
    private static let laterToday = calendar.date(byAdding: .hour, value: 1, to: now) ?? now
    private static let nextWeek = calendar.date(byAdding: .day, value: 7, to: now) ?? now

    private func digest(_ tasks: [VikunjaTask]) -> TodayDigest {
        TodayDigest(tasks: tasks, now: Self.now, calendar: Self.calendar)
    }

    @Test
    func `groups tasks into overdue today and upcoming`() {
        let overdue = VikunjaTask(id: 1, title: "Overdue", dueDate: Self.yesterday, projectID: 1)
        let today = VikunjaTask(id: 2, title: "Today", dueDate: Self.laterToday, projectID: 1)
        let upcoming = VikunjaTask(id: 3, title: "Upcoming", dueDate: Self.nextWeek, projectID: 1)

        let result = digest([upcoming, today, overdue])

        #expect(result.overdue.map(\.id) == [1])
        #expect(result.today.map(\.id) == [2])
        #expect(result.upcoming.map(\.id) == [3])
    }

    @Test
    func `includes the entire seventh calendar day across daylight saving time`() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 4, hour: 12)))
        let tomorrow = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 5)))
        let daySevenEnd = try #require(calendar.date(from: DateComponents(
            year: 2026, month: 3, day: 11, hour: 23, minute: 59, second: 59,
        )))
        let dayEightStart = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 12)))
        let fiveYearsLater = try #require(calendar.date(byAdding: .year, value: 5, to: now))
        let tasks = [
            VikunjaTask(id: 1, title: "Long-term", dueDate: fiveYearsLater, projectID: 1),
            VikunjaTask(id: 2, title: "Day eight", dueDate: dayEightStart, projectID: 1),
            VikunjaTask(id: 3, title: "End of day seven", dueDate: daySevenEnd, projectID: 1),
            VikunjaTask(id: 4, title: "Start of tomorrow", dueDate: tomorrow, projectID: 1),
        ]

        let result = TodayDigest(tasks: tasks, now: now, calendar: calendar)

        #expect(result.allTasks.map(\.id) == [4, 3])
        #expect(result.upcoming.map(\.id) == [4, 3])
        #expect(result.pendingCount == 2)
        #expect(TodayDigest(tasks: tasks, now: tomorrow, calendar: calendar).upcoming.map(\.id) == [3, 2])
    }

    @Test
    func `excludes tasks with no due date`() {
        let result = digest([VikunjaTask(id: 1, title: "Someday", projectID: 1)])

        #expect(result.allTasks.isEmpty)
    }

    @Test
    func `drops A done overdue task from every bucket`() {
        let doneOverdue = VikunjaTask(id: 1, title: "Done", isDone: true, dueDate: Self.yesterday, projectID: 1)

        #expect(digest([doneOverdue]).allTasks.isEmpty)
    }

    @Test
    func `keeps A task done today in the today bucket`() {
        let doneToday = VikunjaTask(id: 1, title: "Done today", isDone: true, dueDate: Self.laterToday, projectID: 1)

        #expect(digest([doneToday]).today.map(\.id) == [1])
    }

    @Test
    func `sorts each bucket by ascending due date then ID`() throws {
        let overdueOlder = VikunjaTask(id: 1, title: "Older", dueDate: Self.twoDaysAgo, projectID: 1)
        let overdueNewer = VikunjaTask(id: 2, title: "Newer", dueDate: Self.yesterday, projectID: 1)
        let twoHoursFromNow = try #require(Self.calendar.date(byAdding: .hour, value: 2, to: Self.now))
        let todayLater = VikunjaTask(id: 3, title: "Later", dueDate: twoHoursFromNow, projectID: 1)
        let todayEarlier = VikunjaTask(id: 4, title: "Earlier", dueDate: Self.laterToday, projectID: 1)

        let result = digest([overdueNewer, overdueOlder, todayLater, todayEarlier])

        #expect(result.overdue.map(\.id) == [1, 2])
        #expect(result.today.map(\.id) == [4, 3])
    }

    @Test
    func `breaks due date ties by ID`() {
        let higher = VikunjaTask(id: 5, title: "Higher", dueDate: Self.laterToday, projectID: 1)
        let lower = VikunjaTask(id: 2, title: "Lower", dueDate: Self.laterToday, projectID: 1)

        #expect(digest([higher, lower]).today.map(\.id) == [2, 5])
    }

    @Test
    func `pending count ignores done tasks`() {
        let pending = VikunjaTask(id: 1, title: "Pending", dueDate: Self.laterToday, projectID: 1)
        let doneToday = VikunjaTask(id: 2, title: "Done", isDone: true, dueDate: Self.laterToday, projectID: 1)

        #expect(digest([pending, doneToday]).pendingCount == 1)
    }

    @Test
    func `bucket for classifies A single task`() {
        let task = VikunjaTask(id: 1, title: "T", dueDate: Self.nextWeek, projectID: 1)

        #expect(TaskDueBucket.bucket(for: task, now: Self.now, calendar: Self.calendar) == .upcoming)
    }
}

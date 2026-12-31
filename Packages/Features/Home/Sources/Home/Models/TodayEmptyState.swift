import Foundation
import VikunjaCore

/// What the Today screen says when the selected filter has no tasks to show.
enum TodayEmptyState: Equatable {
    case nothingScheduled
    case nothingOverdue
    case todayClear(upcomingCount: Int)
    case upcomingClear
    case noSearchResults

    init(filter: TodayFilter, digest: TodayDigest, isSearching: Bool) {
        guard !isSearching else {
            self = .noSearchResults
            return
        }
        self = switch filter {
        case .all: .nothingScheduled
        case .overdue: .nothingOverdue
        case .today: .todayClear(upcomingCount: digest.upcoming.count { !$0.isDone })
        case .upcoming: .upcomingClear
        }
    }

    var title: String {
        switch self {
        case .nothingScheduled: String(localized: "Nothing for today", bundle: .module)
        case .nothingOverdue: String(localized: "Nothing overdue", bundle: .module)
        case .todayClear: String(localized: "Today is clear", bundle: .module)
        case .upcomingClear: String(localized: "The days ahead are clear", bundle: .module)
        case .noSearchResults: String(localized: "Nothing here", bundle: .module)
        }
    }

    var message: String {
        switch self {
        case .nothingScheduled:
            String(localized: "Nothing overdue, nothing for today or the next few days.", bundle: .module)
        case .nothingOverdue:
            String(localized: "You're on top of your due dates.", bundle: .module)
        case .todayClear(upcomingCount: 0):
            String(localized: "Nothing in the next few days either.", bundle: .module)
        case let .todayClear(upcomingCount):
            String(localized: "\(upcomingCount) tasks are waiting in the next few days.", bundle: .module)
        case .upcomingClear:
            String(localized: "Tasks due in the next seven days will show up here.", bundle: .module)
        case .noSearchResults:
            String(localized: "No tasks match your search.", bundle: .module)
        }
    }
}

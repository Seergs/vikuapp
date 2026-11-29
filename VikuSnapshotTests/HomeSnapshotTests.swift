import Foundation
import Home
import SnapshotTesting
import SwiftUI
import UIKit
import VikuDesignSystem
import VikuNavigation
import VikunjaCore
import XCTest

@MainActor
final class HomeSnapshotTests: XCTestCase {
    func testPopulatedHome() async throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "en_US")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 12)))
        let viewModel = try await makeViewModel(today: today, calendar: calendar)

        let view = NavigationStack {
            HomeRootView(viewModel: viewModel)
        }
        .environment(AppRouter())
        .environment(\.vikuReferenceDate, today)
        .environment(\.calendar, calendar)
        .environment(\.timeZone, timeZone)
        .environment(\.locale, locale)
        .environment(\.dynamicTypeSize, .large)
        .environment(\.colorScheme, .light)
        .transaction { $0.disablesAnimations = true }

        let traits = UITraitCollection { traits in
            traits.userInterfaceStyle = .light
            traits.userInterfaceIdiom = .phone
            traits.horizontalSizeClass = .compact
            traits.verticalSizeClass = .regular
            traits.displayScale = 3
            traits.preferredContentSizeCategory = .large
        }

        // Keep locally recorded PNGs in the repository's ignored DerivedData directory.
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "DerivedData/VisualBaselines/HomeSnapshotTests")
        let isRecording = ProcessInfo.processInfo.environment["VIKU_RECORD_SNAPSHOTS"] == "1"
        let failure = verifySnapshot(
            of: view,
            as: .image(layout: .fixed(width: 402, height: 874), traits: traits),
            named: "populated-light",
            record: isRecording ? .all : .never,
            snapshotDirectory: directory.path(),
        )
        if let failure {
            XCTFail(failure)
        }
    }

    private func makeViewModel(today: Date, calendar: Calendar) async throws -> TodayViewModel {
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: today))

        let projectID = EntityID.remote(1)
        let projects = FakeProjectRepository()
        projects.projects = [Project(id: projectID, title: "Studio")]
        let tasks = FakeTaskRepository()
        tasks.tasks = [
            VikunjaTask(id: .remote(1), title: "Review sketches", dueDate: yesterday, projectID: projectID),
            VikunjaTask(
                id: .remote(2), title: "Send the proposal", dueDate: today, priority: .high, projectID: projectID,
            ),
            VikunjaTask(id: .remote(3), title: "Plan next week", dueDate: tomorrow, projectID: projectID),
        ]

        let sync = TestScreenSync()
        let viewModel = TodayViewModel(
            syncTrigger: sync,
            localData: sync,
            taskRepository: tasks,
            bulkUpdateRepository: tasks,
            projectRepository: projects,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()
        XCTAssertEqual(viewModel.tasks.map(\.id).sorted(), tasks.tasks.map(\.id).sorted())
        return viewModel
    }
}

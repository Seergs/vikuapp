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
        let viewModel = try await makeViewModel()
        VisualSnapshot().assert(home(viewModel), named: "populated-light")
    }

    func testPopulatedHomeDark() async throws {
        let viewModel = try await makeViewModel()
        VisualSnapshot(colorScheme: .dark).assert(home(viewModel), named: "populated-dark")
    }

    func testEmptyHome() async throws {
        let viewModel = try await makeViewModel(populated: false)
        VisualSnapshot().assert(home(viewModel), named: "empty")
    }

    func testHomeLoadFailure() async throws {
        let viewModel = try await makeViewModel(failure: .offline)
        VisualSnapshot().assert(home(viewModel), named: "load-failure")
    }

    private func home(_ viewModel: TodayViewModel) -> some View {
        NavigationStack {
            HomeRootView(
                viewModel: viewModel,
                taskSortStore: SnapshotTaskSortStore(),
                favoritesPreference: SnapshotTodayFavoritesPreference(),
            )
        }
    }

    private func makeViewModel(populated: Bool = true, failure: VikunjaError? = nil) async throws -> TodayViewModel {
        let today = VisualSnapshot.referenceDate
        let calendar = VisualSnapshot.standardCalendar
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: today))
        let projectID = EntityID.remote(1)
        let projects = FakeProjectRepository()
        projects.projects = [Project(id: projectID, title: "Studio")]
        projects.fetchError = failure

        let tasks = FakeTaskRepository()
        if populated, failure == nil {
            tasks.tasks = [
                VikunjaTask(id: .remote(1), title: "Review sketches", dueDate: yesterday, projectID: projectID),
                VikunjaTask(
                    id: .remote(2), title: "Send the proposal", dueDate: today, priority: .high, projectID: projectID,
                ),
                VikunjaTask(id: .remote(3), title: "Plan next week", dueDate: tomorrow, projectID: projectID),
            ]
        }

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
        if let failure {
            XCTAssertEqual(viewModel.loadState, .failure(failure.displayMessage))
        } else {
            XCTAssertEqual(viewModel.loadState, .loaded)
            XCTAssertEqual(viewModel.tasks.map(\.id).sorted(), tasks.tasks.map(\.id).sorted())
        }
        return viewModel
    }
}

private final class SnapshotTaskSortStore: TaskSortStore {
    var taskSort = TaskSort.default

    func setTaskSort(_ sort: TaskSort) {
        taskSort = sort
    }
}

private final class SnapshotTodayFavoritesPreference: TodayFavoritesPreference {
    var showsFavoritesInToday = true
}

@MainActor
struct VisualSnapshot {
    nonisolated static let referenceDate = Date(timeIntervalSince1970: 1_768_478_400) // January 15, 2026 at noon UTC.
    static let standardCalendar = Self().calendar

    var colorScheme: ColorScheme = .light
    var locale = Locale(identifier: "en_US")
    var textSize: DynamicTypeSize = .large
    var size = CGSize(width: 402, height: 874)

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        calendar.locale = locale
        return calendar
    }

    func assert(
        _ content: some View,
        named name: String,
        file: StaticString = #filePath,
        testName: String = #function,
        line: UInt = #line,
    ) {
        let view = content
            .environment(AppRouter())
            .environment(\.vikuReferenceDate, Self.referenceDate)
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
            .environment(\.locale, locale)
            .environment(\.dynamicTypeSize, textSize)
            .environment(\.colorScheme, colorScheme)
            .transaction { $0.disablesAnimations = true }

        let traits = UITraitCollection { traits in
            traits.userInterfaceStyle = colorScheme == .dark ? .dark : .light
            traits.userInterfaceIdiom = .phone
            traits.horizontalSizeClass = .compact
            traits.verticalSizeClass = .regular
            traits.displayScale = 3
            traits.preferredContentSizeCategory = UIContentSizeCategory(textSize)
        }

        let source = URL(fileURLWithPath: String(describing: file))
        let defaultDirectory = source.deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "DerivedData/VisualBaselines")
        let environment = ProcessInfo.processInfo.environment
        let baselineDirectory = environment["VIKU_SNAPSHOT_DIRECTORY"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultDirectory
        let directory = baselineDirectory.appending(path: source.deletingPathExtension().lastPathComponent)
        let isRecording = environment["VIKU_RECORD_SNAPSHOTS"] == "1"
        let failure = verifySnapshot(
            of: view,
            as: .image(layout: .fixed(width: size.width, height: size.height), traits: traits),
            named: name,
            record: isRecording ? .all : .never,
            snapshotDirectory: directory.path(),
            file: file,
            testName: testName,
            line: line,
        )
        if let failure {
            // SnapshotTesting reports a successful write as a failure in record mode.
            if isRecording, failure.hasPrefix("Record mode is on. Automatically recorded snapshot:") {
                return
            }
            XCTFail(failure, file: file, line: line)
        }
    }
}

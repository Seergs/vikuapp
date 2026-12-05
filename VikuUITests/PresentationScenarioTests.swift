import UIKit
import XCTest

@MainActor
final class PresentationScenarioTests: XCTestCase {
    /// March 1 at 01:30 UTC is still February 29 in Los Angeles.
    private let referenceDate = Date(timeIntervalSince1970: 1_709_256_600)

    func testHomeAndCalendarUseSameLocalDayAcrossUTCMonthBoundary() {
        continueAfterFailure = false
        let timeZone = TimeZone(identifier: "America/Los_Angeles")
        XCTAssertNotNil(timeZone)
        let application = UITestApp(presentation: .init(referenceDate: referenceDate, timeZone: timeZone))
        defer { application.terminate() }

        let today = application.launch()
        today.assertFixtureVisible()
        today.showTodayTasks()
        today.assertTaskVisible("UI Test: Plan today")
        today.assertTaskAbsent("UI Test: Review overdue")

        let app = application.app
        openCalendar(in: app)
        let month = app.staticTexts["calendar.monthTitle"]
        let selectedDay = app.staticTexts["calendar.selectedDay"]
        XCTAssertEqual(month.label, "February 2024")
        XCTAssertEqual(selectedDay.label.lowercased(), "today")
        XCTAssertTrue(app.staticTexts["UI Test: Plan today"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["UI Test: Review overdue"].exists)

        app.buttons["calendar.nextMonth"].tap()
        XCTAssertTrue(month.wait(for: \.label, toEqual: "March 2024", timeout: 5))
        app.buttons["calendar.jumpToToday"].tap()
        XCTAssertTrue(month.wait(for: \.label, toEqual: "February 2024", timeout: 5))

        application.relaunch(offline: true).assertFixtureVisible()
        openCalendar(in: app)
        XCTAssertEqual(month.label, "February 2024")
        XCTAssertTrue(app.staticTexts["UI Test: Plan today"].waitForExistence(timeout: 5))
    }

    func testSpanishLocaleAndAccessibilityTextSizeReachRenderedViews() {
        continueAfterFailure = false
        let timeZone = TimeZone(identifier: "America/Los_Angeles")
        XCTAssertNotNil(timeZone)
        var presentation = UITestApp.Presentation(
            referenceDate: referenceDate, timeZone: timeZone,
            language: "es", locale: Locale(identifier: "es_MX"), textSize: .large,
        )
        let standard = UITestApp(presentation: presentation)
        let standardHeight = taskTitleHeight(in: standard)
        standard.terminate()

        presentation.textSize = .accessibilityExtraExtraExtraLarge
        let large = UITestApp(presentation: presentation)
        defer { large.terminate() }
        XCTAssertGreaterThan(taskTitleHeight(in: large), standardHeight)

        openCalendar(in: large.app, tab: "Calendario")
        let month = large.app.staticTexts["calendar.monthTitle"].label.lowercased()
        XCTAssertTrue(month.contains("febrero"))
        XCTAssertTrue(month.contains("2024"))
    }

    private func taskTitleHeight(in application: UITestApp) -> CGFloat {
        application.launch().showTodayTasks()
        let task = application.app.staticTexts["task.remote.1.title"]
        XCTAssertTrue(task.waitForExistence(timeout: 10))
        return task.frame.height
    }

    private func openCalendar(in app: XCUIApplication, tab: String = "Calendar") {
        let button = app.tabBars.buttons[tab]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        XCTAssertTrue(app.staticTexts["calendar.monthTitle"].waitForExistence(timeout: 10))
    }
}

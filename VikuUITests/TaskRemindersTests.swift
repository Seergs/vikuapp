import XCTest

@MainActor
final class TaskRemindersTests: XCTestCase {
    func testTaskRemindersCanBeManagedOffline() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch(scenario: .cached)
        _ = today.openTask("UI Test: Plan today")

        let app = application.app
        app.buttons["taskDetail.more"].tap()
        let reminders = app.buttons["Reminders"]
        XCTAssertTrue(reminders.waitForExistence(timeout: 5))
        reminders.tap()

        let list = app.navigationBars["Reminders"]
        let addReminder = app.buttons["taskReminders.add"]
        let row = app.buttons["taskReminders.row.0"]
        let secondRow = app.buttons["taskReminders.row.1"]
        let picker = app.navigationBars["Reminder"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertFalse(list.exists)
        picker.buttons["Cancel"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))

        let detailReminders = app.buttons["taskDetail.reminders"]
        XCTAssertTrue(detailReminders.wait(for: \.label, toEqual: "Add Reminder", timeout: 5))
        detailReminders.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertFalse(list.exists)
        picker.buttons["Save"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        XCTAssertTrue(detailReminders.wait(for: \.label, toEqual: "Manage", timeout: 5))
        detailReminders.tap()
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertTrue(row.waitForExistence(timeout: 5))

        row.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        app.buttons["Relative"].tap()
        let week = app.buttons["1 week before"]
        XCTAssertTrue(week.waitForExistence(timeout: 5))
        week.tap()
        app.buttons["After"].tap()
        picker.buttons["Save"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("after due date"))

        addReminder.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.buttons["Save"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        XCTAssertTrue(secondRow.waitForExistence(timeout: 5))

        row.swipeLeft()
        let remove = app.buttons["taskReminders.remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        captureSwipeAction(remove)
        remove.tap()
        XCTAssertTrue(secondRow.waitForNonExistence(timeout: 5))

        row.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        app.buttons["Remove Reminder"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        XCTAssertTrue(list.waitForNonExistence(timeout: 5))
        XCTAssertTrue(detailReminders.wait(for: \.label, toEqual: "Add Reminder", timeout: 5))
        detailReminders.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertFalse(list.exists)
    }

    private func captureSwipeAction(_ button: XCUIElement) {
        let attachment = XCTAttachment(screenshot: button.screenshot())
        attachment.name = "Reminder swipe action"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

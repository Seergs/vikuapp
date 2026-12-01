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
        let list = app.navigationBars["Reminders"]
        let row = app.buttons["taskReminders.row.0"]
        let secondRow = app.buttons["taskReminders.row.1"]
        let picker = app.navigationBars["Reminder"]
        openAndCancelReminderFromToolbar(in: app)

        let addShortcut = app.buttons["taskDetail.reminders.shortcut"]
        let addDetails = app.staticTexts["Add Details"]
        XCTAssertTrue(addShortcut.waitForExistence(timeout: 5))
        XCTAssertTrue(addDetails.exists)
        XCTAssertGreaterThan(addShortcut.frame.minX, addDetails.frame.maxX)
        addShortcut.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertFalse(list.exists)
        picker.buttons["Save"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        let detailReminders = app.buttons["taskDetail.reminders"]
        XCTAssertTrue(detailReminders.waitForExistence(timeout: 5))
        XCTAssertFalse(addShortcut.exists)
        XCTAssertFalse(addDetails.exists)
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

        assertMultipleRemindersAreSummarized(in: app)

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
        XCTAssertTrue(addShortcut.waitForExistence(timeout: 5))
        XCTAssertTrue(addDetails.exists)
        addShortcut.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertFalse(list.exists)
    }

    private func assertMultipleRemindersAreSummarized(in app: XCUIApplication) {
        let list = app.navigationBars["Reminders"]
        let picker = app.navigationBars["Reminder"]
        let secondRow = app.buttons["taskReminders.row.1"]
        app.buttons["taskReminders.add"].tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.buttons["Save"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        XCTAssertTrue(secondRow.waitForExistence(timeout: 5))

        list.buttons["Done"].tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 5))
        let detailReminders = app.buttons["taskDetail.reminders"]
        let summary = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Multiple reminders"),
            object: detailReminders,
        )
        XCTAssertEqual(XCTWaiter.wait(for: [summary], timeout: 5), .completed)
        detailReminders.tap()
        XCTAssertTrue(secondRow.waitForExistence(timeout: 5))
    }

    private func openAndCancelReminderFromToolbar(in app: XCUIApplication) {
        app.buttons["taskDetail.more"].tap()
        let reminders = app.buttons["taskDetail.toolbar.reminders"]
        XCTAssertTrue(reminders.waitForExistence(timeout: 5))
        reminders.tap()

        let picker = app.navigationBars["Reminder"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Reminders"].exists)
        picker.buttons["Cancel"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
    }

    private func captureSwipeAction(_ button: XCUIElement) {
        let attachment = XCTAttachment(screenshot: button.screenshot())
        attachment.name = "Reminder swipe action"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

import XCTest

@MainActor
final class TaskDetailNavigationTests: XCTestCase {
    func testAttachmentSourcePickerCanBeDismissedAndReopened() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        _ = today.openTask("UI Test: Plan today")

        let app = application.app
        let add = app.buttons["taskDetail.addAttachment"]
        for _ in 0 ..< 5 where !add.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(add.isHittable)
        add.tap()

        let files = app.buttons["Files"].firstMatch
        let photoLibrary = app.buttons["Photo Library"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 5))
        XCTAssertTrue(photoLibrary.exists)
        let cancel = app.buttons["Cancel"]
        if cancel.exists {
            cancel.tap()
        } else {
            app.navigationBars["Task Details"].staticTexts["Task Details"].tap()
        }
        XCTAssertTrue(photoLibrary.waitForNonExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(photoLibrary.waitForExistence(timeout: 5))
    }

    func testImageOnlyDescriptionOffersSeparatePreviewAndEditor() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        _ = today.openTask("UI Test: Review overdue")

        let app = application.app
        let edit = app.buttons["taskDetail.editDescription"]
        let image = app.buttons["Test image"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertTrue(image.waitForExistence(timeout: 5))
        XCTAssertEqual(edit.label, "Edit Description")
        XCTAssertGreaterThanOrEqual(edit.frame.minY, image.frame.maxY)
        edit.tap()

        let editor = app.descendants(matching: .any)["taskDetail.descriptionEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue((editor.value as? String)?.contains("<img") == true)
        let finish = app.buttons["taskDetail.finishEditing"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        finish.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))

        XCTAssertTrue(image.waitForExistence(timeout: 5))
        image.tap()
        XCTAssertTrue(app.otherElements["QLPreviewControllerView"].waitForExistence(timeout: 5))
    }

    func testDetailMetadataSurvivesEditingAndReturningFromToday() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        today.assertFixtureVisible()
        let title = "UI Test: Plan today"

        let detail = today.openTask(title)
        let app = application.app
        let descriptionText = app.staticTexts["Draft agenda"]
        XCTAssertTrue(descriptionText.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["taskDetail.editDescription"].exists)
        descriptionText.tap()
        let editor = app.descendants(matching: .any)["taskDetail.descriptionEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        app.buttons["taskDetail.finishEditing"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))

        detail.assertNavigationMetadata(priority: "High")
        detail.selectLowPriority()
        detail.assertNavigationMetadata(priority: "Low")
        let returnedToday = detail.backToToday()
        returnedToday.assertFixtureVisible()

        let reopenedDetail = returnedToday.openTask(title)
        reopenedDetail.assertNavigationMetadata(priority: "Low")
        reopenedDetail.backToToday().assertFixtureVisible()
    }
}

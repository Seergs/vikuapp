import XCTest

@MainActor
final class TaskDetailNavigationTests: XCTestCase {
    func testTitleOnlyTaskShowsShortcutsAndMovesMissingFieldsIntoMetadataCard() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        application.launch().assertFixtureVisible()

        let app = application.app
        let navigation = AppPage(app: app)
        let title = "UI Test: Title only"
        let quickAdd = navigation.openQuickAdd()
        quickAdd.enterTitle(title)
        quickAdd.submit()

        let search = navigation.showSearch()
        search.search(for: title)
        _ = search.openResult(title)

        let dueDate = app.buttons["taskDetail.dueDate.shortcut"]
        let priority = app.buttons["taskDetail.priority.shortcut"]
        let reminders = app.buttons["taskDetail.reminders.shortcut"]
        let labels = app.buttons["taskDetail.labels.shortcut"]
        let addDetails = app.staticTexts["Add Details"]
        XCTAssertTrue(dueDate.waitForExistence(timeout: 5))
        XCTAssertTrue(priority.exists)
        XCTAssertTrue(reminders.exists)
        XCTAssertTrue(labels.exists)
        XCTAssertFalse(addDetails.exists)

        let addSubtask = app.buttons["taskDetail.addSubtask"]
        let addAttachment = app.buttons["taskDetail.addAttachment"]
        let addRelation = app.buttons["taskDetail.addRelation"]
        XCTAssertTrue(addSubtask.exists)
        XCTAssertTrue(addAttachment.waitForExistence(timeout: 5))
        XCTAssertTrue(addRelation.exists)
        let comments = app.staticTexts["No comments yet."]
        XCTAssertTrue(comments.waitForExistence(timeout: 5))
        for shortcut in [addSubtask, addAttachment, addRelation] {
            XCTAssertLessThan(shortcut.frame.maxY, comments.frame.minY)
        }

        priority.tap()
        let low = app.buttons["taskDetail.priority.1"]
        XCTAssertTrue(low.waitForExistence(timeout: 5))
        low.tap()
        let priorityRow = app.buttons["taskDetail.priority"]
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Low'"), object: priorityRow)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed)
        XCTAssertFalse(priority.exists)
        XCTAssertTrue(addDetails.exists)
        XCTAssertGreaterThan(addDetails.frame.minY, priorityRow.frame.minY)
        XCTAssertGreaterThan(dueDate.frame.minX, addDetails.frame.maxX)
        XCTAssertTrue(reminders.exists)
        XCTAssertTrue(labels.exists)
    }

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
            // The popover blocks accessibility hits on the dimmed background.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.16)).tap()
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

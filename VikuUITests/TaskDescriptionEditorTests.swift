import XCTest

@MainActor
final class TaskDescriptionEditorTests: XCTestCase {
    func testTappingDescriptionOpensSheetWithExplicitCancelAndSave() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch(scenario: .descriptionEditor)
        today.assertFixtureVisible()
        let detail = today.openTask("UI Test: Plan today")
        detail.assertTaskTitle("UI Test: Plan today")

        let app = detail.app
        let placeholder = app.buttons["Add description..."]
        XCTAssertTrue(placeholder.waitForExistence(timeout: 5))
        let rowTrailingEdge = placeholder.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        let rowTrailingX = rowTrailingEdge.screenPoint.x
        rowTrailingEdge.tap()

        let sheet = app.navigationBars["Edit Description"]
        let save = sheet.buttons["Save"]
        let cancel = sheet.buttons["Cancel"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)

        let webView = app.webViews.firstMatch
        let editor = webView.textViews.firstMatch
        XCTAssertTrue(webView.textViews["Add description..."].waitForExistence(timeout: 10))
        assertFormattingBarAboveKeyboard(in: app)
        editor.typeText("Discard this draft")
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        cancel.tap()
        let discardChanges = app.buttons["Discard Changes"]
        XCTAssertTrue(discardChanges.waitForExistence(timeout: 5))
        discardChanges.tap()
        XCTAssertTrue(placeholder.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["taskDetail.descriptionDraft"].exists)

        placeholder.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled)
        editor.tap()
        editor.typeText("Saved from the sheet")
        dismissKeyboard(in: app)
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        save.tap()

        let description = app.staticTexts["Saved from the sheet"]
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        let trailingOffset = rowTrailingX - description.frame.midX
        description.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: trailingOffset, dy: 0)).tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)

        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        // Tapping the lower writing area still brings up the keyboard.
        webView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).tap()
        editor.typeText(" and discarded")
        assertFormattingBarAboveKeyboard(in: app)
        dismissKeyboard(in: app)
        let discardDraft = app.buttons["Discard Draft"]
        XCTAssertTrue(discardDraft.waitForExistence(timeout: 5))
        discardDraft.tap()
        let restored = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Saved from the sheet"), object: editor,
        )
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 5), .completed)
        XCTAssertTrue(discardDraft.waitForNonExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
    }

    func testCancellingImageSelectionKeepsTheDescriptionDraft() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let detail = application.launch(scenario: .descriptionEditor).openTask("UI Test: Plan today")
        let app = detail.app
        let placeholder = app.buttons["Add description..."]
        XCTAssertTrue(placeholder.waitForExistence(timeout: 5))
        placeholder.tap()

        let editor = app.webViews.firstMatch.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.typeText("Keep this draft")
        let insertImage = app.buttons["descriptionEditor.insertImage"]
        XCTAssertTrue(insertImage.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        insertImage.tap()
        let picker = app.sheets.firstMatch
        XCTAssertTrue(picker.buttons["Photo Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(picker.buttons["Files"].exists)
        // SwiftUI can present the source dialog without a Cancel button.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(picker.buttons["Photo Library"].waitForNonExistence(timeout: 5))

        let savedDraft = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Keep this draft"), object: editor,
        )
        XCTAssertEqual(XCTWaiter.wait(for: [savedDraft], timeout: 5), .completed)
        XCTAssertTrue(app.navigationBars["Edit Description"].buttons["Save"].isEnabled)
    }

    func testChangingHeadingStyleKeepsTheKeyboardReadyForTyping() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let detail = application.launch(scenario: .descriptionEditor).openTask("UI Test: Plan today")
        let app = detail.app
        let placeholder = app.buttons["Add description..."]
        XCTAssertTrue(placeholder.waitForExistence(timeout: 5))
        placeholder.tap()

        let editor = app.webViews.firstMatch.textViews.firstMatch
        let heading = app.buttons["Heading"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        editor.typeText("###### Title")
        let heading6 = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Heading 6"), object: heading,
        )
        XCTAssertEqual(XCTWaiter.wait(for: [heading6], timeout: 5), .completed)

        heading.tap()
        XCTAssertTrue(app.buttons["Heading 4"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Heading 5"].exists)
        XCTAssertFalse(app.buttons["Heading 6"].exists)
        app.buttons["Heading 1"].tap()
        let headingSelected = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Heading 1"), object: heading,
        )
        XCTAssertEqual(XCTWaiter.wait(for: [headingSelected], timeout: 5), .completed)
        assertFormattingBarAboveKeyboard(in: app)
        editor.typeText(" with more text")

        heading.tap()
        let paragraph = app.buttons["Paragraph"]
        XCTAssertTrue(paragraph.waitForExistence(timeout: 5))
        paragraph.tap()
        let paragraphSelected = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Paragraph"), object: heading,
        )
        XCTAssertEqual(XCTWaiter.wait(for: [paragraphSelected], timeout: 5), .completed)
        assertFormattingBarAboveKeyboard(in: app)
        let editorText = (editor.value as? String)?.trimmingCharacters(in: .newlines)
        XCTAssertEqual(editorText, "Title with more text")
    }

    private func dismissKeyboard(in app: XCUIApplication) {
        let button = app.buttons["Hide Keyboard"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
    }

    private func assertFormattingBarAboveKeyboard(in app: XCUIApplication) {
        let keyboard = app.keyboards.firstMatch
        let hideKeyboard = app.buttons["Hide Keyboard"]
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertTrue(hideKeyboard.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertLessThanOrEqual(hideKeyboard.frame.maxY, keyboard.frame.minY)
    }

    func testDescriptionKeepsAvailableAndUnavailableImagesAfterSaving() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let detail = application.launch(scenario: .descriptionEditor).openTask("UI Test: Review overdue")
        let app = detail.app
        let description = app.staticTexts["Text with attachments"]
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        description.tap()

        let sheet = app.navigationBars["Edit Description"]
        let save = sheet.buttons["Save"]
        let webView = app.webViews.firstMatch
        let available = webView.images["Fixture attachment"]
        let unavailable = webView.staticTexts["Image unavailable"]
        XCTAssertTrue(available.waitForExistence(timeout: 10))
        XCTAssertTrue(unavailable.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)

        webView.staticTexts["Text with attachments"].tap()
        webView.textViews.firstMatch.typeText("Edited")
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        save.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

        let editedDescription = app.staticTexts
            .containing(NSPredicate(format: "label CONTAINS %@", "Edited")).firstMatch
        XCTAssertTrue(editedDescription.waitForExistence(timeout: 5))
        editedDescription.tap()
        XCTAssertTrue(available.waitForExistence(timeout: 10))
        XCTAssertTrue(unavailable.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
    }

    func testDraftCanBeKeptResumedAfterRelaunchAndDiscardedInsideTheEditor() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch(scenario: .descriptionEditor)
        today.assertFixtureVisible()
        let detail = today.openTask("UI Test: Plan today")
        let app = detail.app
        let addDescription = app.buttons["Add description..."]
        XCTAssertTrue(addDescription.waitForExistence(timeout: 5))
        addDescription.tap()

        let editor = app.webViews.firstMatch.textViews.firstMatch
        let status = app.staticTexts["descriptionEditor.draftStatus"]
        let sheet = app.navigationBars["Edit Description"]
        let hideKeyboard = app.buttons["Hide Keyboard"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        editor.typeText("Draft across relaunch")
        XCTAssertTrue(status.wait(for: \.label, toEqual: "Draft saved on this iPhone", timeout: 5))
        XCTAssertTrue(hideKeyboard.waitForExistence(timeout: 5))
        hideKeyboard.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))

        sheet.buttons["Cancel"].tap()
        let keepDraft = app.buttons["Keep Draft"]
        XCTAssertTrue(keepDraft.waitForExistence(timeout: 5))
        keepDraft.tap()

        let draftRow = app.staticTexts["taskDetail.descriptionDraft"]
        XCTAssertTrue(draftRow.waitForExistence(timeout: 5))
        XCTAssertTrue(draftRow.label.hasPrefix("Unsaved draft "))
        XCTAssertFalse(draftRow.label.contains("·"))
        XCTAssertTrue(addDescription.exists)
        XCTAssertFalse(app.staticTexts["Draft across relaunch"].exists)
        application.terminate()

        let reopened = application.relaunch()
        _ = reopened.openTask("UI Test: Plan today")
        XCTAssertTrue(draftRow.waitForExistence(timeout: 5))
        XCTAssertTrue(addDescription.exists)
        app.buttons["Continue"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertEqual(editor.value as? String, "Draft across relaunch")
        XCTAssertTrue(status.label.hasPrefix("Draft from"))

        editor.tap()
        editor.typeText(" again")
        XCTAssertTrue(status.wait(for: \.label, toEqual: "Draft saved on this iPhone", timeout: 5))
        app.buttons["Discard Draft"].tap()
        XCTAssertTrue(sheet.exists)
        XCTAssertTrue(status.waitForNonExistence(timeout: 5))
        XCTAssertFalse(sheet.buttons["Save"].isEnabled)
        sheet.buttons["Cancel"].tap()
        XCTAssertTrue(addDescription.waitForExistence(timeout: 5))
        XCTAssertTrue(draftRow.waitForNonExistence(timeout: 5))
    }
}

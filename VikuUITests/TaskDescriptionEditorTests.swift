import XCTest

@MainActor
final class TaskDescriptionEditorTests: XCTestCase {
    func testLongDescriptionScrollsToTheBottomEdgeWithTheKeyboardClosed() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let app = application.launch(scenario: .longDescriptionEditor).openTask("UI Test: Review overdue").app
        let firstLine = app.staticTexts["Start of the description"]
        XCTAssertTrue(firstLine.waitForExistence(timeout: 5))
        firstLine.tap()

        let webView = app.webViews.firstMatch
        XCTAssertTrue(webView.staticTexts["Start of the description"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertFalse(app.buttons["Hide Keyboard"].exists)
        XCTAssertEqual(webView.frame.maxY, app.frame.maxY, accuracy: 1)

        let lastLine = webView.staticTexts["End of the description"]
        for _ in 0 ..< 12 {
            if lastLine.isHittable {
                break
            }
            webView.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(lastLine.isHittable)
        XCTAssertLessThan(lastLine.frame.maxY, webView.frame.maxY)
    }

    func testCodeBlockKeepsTypedTextAndRestoresKeyboardAssistance() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let detail = application.launch(scenario: .descriptionEditor).openTask("UI Test: Plan today")
        let app = detail.app
        let placeholder = app.buttons["Add description..."]
        XCTAssertTrue(placeholder.waitForExistence(timeout: 5))
        placeholder.tap()

        let keyboard = app.keyboards.firstMatch
        let editor = app.webViews.firstMatch.textViews.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
        let delete = XCUIKeyboardKey.delete.rawValue
        editor.typeText("a" + delete)
        let shift = keyboard.buttons["shift"]
        let proseUsesAutoCapitalization = shift.isSelected

        func toggleCodeBlock() {
            app.buttons["descriptionEditor.insert"].tap()
            app.buttons["Code Block"].firstMatch.tap()
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            editor.typeText("a" + delete)
        }

        toggleCodeBlock()
        XCTAssertFalse(shift.isSelected)
        for key in ["h", "o", "a", "l", "space"] {
            keyboard.keys.matching(NSPredicate(format: "identifier == %@ OR label ==[c] %@", key, key)).firstMatch.tap()
        }
        XCTAssertEqual((editor.value as? String)?.trimmingCharacters(in: .newlines), "hoal ")

        editor.typeText(String(repeating: delete, count: "hoal ".count))
        toggleCodeBlock()
        XCTAssertEqual(shift.isSelected, proseUsesAutoCapitalization)
    }

    func testTappingDescriptionOpensSheetWithExplicitCancelAndSave() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch(scenario: .descriptionEditor)
        today.assertFixtureVisible()
        today.openTask("UI Test: Plan today").assertTaskTitle("UI Test: Plan today")

        let app = application.app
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
        XCTAssertGreaterThanOrEqual(webView.frame.maxY, app.buttons["Hide Keyboard"].frame.maxY)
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

    func testClosingImageMenuKeepsTheDescriptionDraft() {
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
        let insert = app.buttons["descriptionEditor.insert"]
        XCTAssertTrue(insert.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        insert.tap()
        let options = ["Table", "Photo or Image", "Code Block", "Quote", "Divider Line"].map {
            app.buttons[$0].firstMatch
        }
        let insertImage = options[1]
        XCTAssertTrue(insertImage.waitForExistence(timeout: 5))
        XCTAssertTrue(options.allSatisfy(\.exists))
        let positions = options.map(\.frame.minY)
        XCTAssertEqual(positions, positions.sorted())
        insertImage.tap()
        let photos = app.buttons["Photo Library"].firstMatch
        XCTAssertTrue(photos.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Files"].firstMatch.exists)
        XCTAssertFalse(app.sheets.firstMatch.exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(photos.waitForNonExistence(timeout: 5))
        XCTAssertTrue(insert.waitForExistence(timeout: 5))

        let savedDraft = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Keep this draft"), object: editor,
        )
        XCTAssertEqual(XCTWaiter.wait(for: [savedDraft], timeout: 5), .completed)
        XCTAssertTrue(app.navigationBars["Edit Description"].buttons["Save"].isEnabled)
    }

    func testFormattingPanelReplacesTheKeyboardAndReturnsToTyping() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let detail = application.launch(scenario: .descriptionEditor).openTask("UI Test: Plan today")
        let app = detail.app
        let placeholder = app.buttons["Add description..."]
        XCTAssertTrue(placeholder.waitForExistence(timeout: 5))
        placeholder.tap()

        let editor = app.webViews.firstMatch.textViews.firstMatch
        let formatting = app.buttons["descriptionEditor.openFormatting"]
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(formatting.waitForExistence(timeout: 5))
        editor.typeText("A draft")
        formatting.tap()

        let title = app.buttons["Title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        title.tap()
        XCTAssertTrue(title.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(keyboard.exists)

        app.buttons["Close Formatting"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        assertFormattingBarAboveKeyboard(in: app)
        editor.typeText(" with more text")
        let editorText = (editor.value as? String)?.trimmingCharacters(in: .newlines)
        XCTAssertEqual(editorText, "A draft with more text")
    }

    func testInsertingATableSwitchesToTableActions() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let detail = application.launch(scenario: .descriptionEditor).openTask("UI Test: Plan today")
        let app = detail.app
        app.buttons["Add description..."].tap()

        let insert = app.buttons["descriptionEditor.insert"]
        XCTAssertTrue(insert.wait(for: \.isHittable, toEqual: true, timeout: 10))
        insert.tap()
        let insertTable = app.buttons["Table"].firstMatch
        XCTAssertTrue(insertTable.waitForExistence(timeout: 5))
        insertTable.tap()

        let addRow = app.buttons["Add Row Below"]
        let addColumn = app.buttons["Add Column to the Right"]
        XCTAssertTrue(addRow.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertTrue(addColumn.isEnabled)
        XCTAssertTrue(app.staticTexts["Table"].exists)
        XCTAssertFalse(insert.exists)
        let webView = app.webViews.firstMatch
        let appendRow = webView.buttons["Append Row"]
        let appendColumn = webView.buttons["Append Column"]
        XCTAssertTrue(appendRow.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(appendColumn.isHittable)
        appendRow.tap()
        appendColumn.tap()
        XCTAssertTrue(app.keyboards.firstMatch.exists)

        chooseTableAction("Move Right", from: "Column Actions", in: app)
        chooseTableAction("Move Left", from: "Column Actions", in: app)
        chooseTableAction("Insert Below", from: "Row Actions", in: app)

        let tableOptions = app.buttons["Table Options"]
        tableOptions.tap()
        let firstRowAsHeader = app.descendants(matching: .any).matching(identifier: "First Row as Header").firstMatch
        XCTAssertTrue(firstRowAsHeader.waitForExistence(timeout: 5))
        XCTAssertLessThan(firstRowAsHeader.frame.minY, app.buttons["Add Row Above"].firstMatch.frame.minY)
        XCTAssertLessThan(firstRowAsHeader.frame.minY, app.buttons["Add Column to the Left"].firstMatch.frame.minY)
        XCTAssertFalse(app.buttons["Toggle Header Column"].exists)
        firstRowAsHeader.tap()
        if !firstRowAsHeader.exists {
            tableOptions.tap()
        }
        let deleteTable = app.buttons["Delete Table"].firstMatch
        XCTAssertTrue(deleteTable.waitForExistence(timeout: 5))
        XCTAssertLessThan(app.buttons["Delete Row"].firstMatch.frame.minY, deleteTable.frame.minY)
        XCTAssertLessThan(app.buttons["Delete Column"].firstMatch.frame.minY, deleteTable.frame.minY)
        XCTAssertFalse(app.buttons["Merge Cells"].exists)
        XCTAssertFalse(app.buttons["Split Cell"].exists)
        deleteTable.tap()
        XCTAssertTrue(insert.waitForExistence(timeout: 5))
        XCTAssertFalse(addRow.exists)
    }

    private func chooseTableAction(_ action: String, from menu: String, in app: XCUIApplication) {
        let control = app.buttons[menu]
        XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 5))
        control.tap()

        let item = app.buttons[action]
        XCTAssertTrue(item.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(item.isEnabled)
        item.tap()
        XCTAssertTrue(item.waitForNonExistence(timeout: 5))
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

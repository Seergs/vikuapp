import XCTest

@MainActor
final class TaskDescriptionEditorTests: XCTestCase {
    func testLinkToolbarAppliesLinkToSelectedTextAndRestoresEditing() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let app = application.launch(scenario: .descriptionEditor).openTask("UI Test: Plan today").app
        let addDescription = app.buttons["Add description..."]
        XCTAssertTrue(addDescription.waitForExistence(timeout: 5))
        addDescription.tap()

        let webView = app.webViews.firstMatch
        let editor = webView.textViews.firstMatch
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
        editor.typeText("Agenda")
        let word = webView.staticTexts["Agenda"]
        XCTAssertTrue(word.waitForExistence(timeout: 5))
        word.doubleTap()

        let linkButton = app.buttons["descriptionEditor.link"]
        XCTAssertTrue(linkButton.waitForExistence(timeout: 5))
        linkButton.tap()
        let url = app.textFields["descriptionEditor.linkURL"]
        XCTAssertTrue(url.waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["descriptionEditor.linkText"].exists)
        url.typeText("example.test/agenda")
        app.navigationBars["Insert Link"].buttons["Insert"].tap()
        XCTAssertTrue(url.waitForNonExistence(timeout: 5))
        XCTAssertTrue(webView.links["Agenda"].waitForExistence(timeout: 5))
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))

        XCTAssertEqual(linkButton.label, "Edit Link")
        linkButton.tap()
        XCTAssertTrue(url.waitForExistence(timeout: 5))
        XCTAssertEqual(url.value as? String, "https://example.test/agenda")
        XCTAssertTrue(app.navigationBars["Edit Link"].buttons["Save"].exists)
        app.buttons["Remove Link"].tap()
        XCTAssertTrue(url.waitForNonExistence(timeout: 5))
        XCTAssertTrue(webView.links["Agenda"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(word.exists)
    }

    func testTogglingChecklistItemKeepsKeyboardClosed() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let app = application.launch().openTask("UI Test: Plan today").app
        let description = app.staticTexts["Draft agenda"]
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        description.tap()

        let webView = app.webViews.firstMatch
        let check = webView.descendants(matching: .any)["Task item checkbox for Send agenda"].firstMatch
        XCTAssertTrue(check.waitForExistence(timeout: 10), webView.debugDescription)
        let save = app.navigationBars["Edit Description"].buttons["Save"]
        let keyboard = app.keyboards.firstMatch
        XCTAssertFalse(keyboard.exists)
        XCTAssertFalse(save.isEnabled)

        check.tap()
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertFalse(keyboard.exists)
        XCTAssertFalse(app.buttons["Hide Keyboard"].exists)
    }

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
        let webView = app.webViews.firstMatch
        let editor = webView.textViews.firstMatch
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
        // WebKit includes the inline toolbar in the editor's accessibility value.
        let codeLine = (editor.value as? String)?.split(whereSeparator: \.isNewline).last
        XCTAssertEqual(codeLine, "hoal ")
        let copy = webView.buttons["Copy"]
        XCTAssertTrue(copy.exists)
        copy.tap()
        XCTAssertTrue(webView.staticTexts["Copied"].waitForExistence(timeout: 2))
        XCTAssertTrue(keyboard.exists)

        editor.typeText(String(repeating: delete, count: "hoal ".count))
        toggleCodeBlock()
        XCTAssertEqual(shift.isSelected, proseUsesAutoCapitalization)
    }

    func testFocusingContentNearTheBottomKeepsItAboveTheToolbar() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let app = application.launch(scenario: .longDescriptionEditor).openTask("UI Test: Review overdue").app
        let description = app.staticTexts["Start of the description"]
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        description.tap()

        let webView = app.webViews.firstMatch
        let keyboard = app.keyboards.firstMatch
        let dismissKeyboard = app.buttons["Hide Keyboard"]
        let endOfDescription = "End of the description"
        let visibleParagraph = "Paragraph 32 in a long description."
        for text in ["Paragraph 12 in a long description.", endOfDescription, visibleParagraph, "Last table cell"] {
            let target = webView.staticTexts[text]
            let scrollTarget = text == visibleParagraph ? webView.staticTexts[endOfDescription] : target
            for _ in 0 ..< 12 where !scrollTarget.isHittable {
                webView.swipeUp(velocity: .fast)
            }
            XCTAssertTrue(target.isHittable)
            let originalY = target.frame.minY
            target.tap()
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            XCTAssertTrue(dismissKeyboard.waitForExistence(timeout: 5))
            XCTAssertTrue(target.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertLessThanOrEqual(target.frame.maxY, dismissKeyboard.frame.minY + 1)
            if text == visibleParagraph {
                XCTAssertEqual(target.frame.minY, originalY, accuracy: 3)
            }
            dismissKeyboard.tap()
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        }
    }

    func testShowingDraftBarKeepsLastLineAboveTheToolbar() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let app = application.launch(scenario: .longDescriptionEditor).openTask("UI Test: Review overdue").app
        let description = app.staticTexts["Start of the description"]
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        description.tap()

        let webView = app.webViews.firstMatch
        let lastLine = webView.staticTexts["End of the description"]
        for _ in 0 ..< 12 where !lastLine.isHittable {
            webView.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(lastLine.isHittable)
        lastLine.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).tap()
        let hideKeyboard = app.buttons["Hide Keyboard"]
        XCTAssertTrue(hideKeyboard.waitForExistence(timeout: 5))
        XCTAssertTrue(lastLine.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertLessThanOrEqual(lastLine.frame.maxY, hideKeyboard.frame.minY + 1)
        let originalY = lastLine.frame.minY

        webView.textViews.firstMatch.typeText("!")
        let status = app.staticTexts["descriptionEditor.draftStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        let editedLine = webView.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "End of the descript"),
        ).firstMatch
        XCTAssertTrue(editedLine.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertLessThanOrEqual(editedLine.frame.maxY, hideKeyboard.frame.minY + 1)
        XCTAssertEqual(editedLine.frame.minY, originalY, accuracy: 3)
    }

    func testHideKeyboardStaysAtTheTrailingEdgeWhenTextIsSelected() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let app = application.launch(scenario: .longDescriptionEditor).openTask("UI Test: Review overdue").app
        let description = app.staticTexts["Start of the description"]
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        description.tap()

        let line = app.webViews.firstMatch.staticTexts["Start of the description"]
        let keyboard = app.keyboards.firstMatch
        let hideKeyboard = app.buttons["Hide Keyboard"]
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        line.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertTrue(hideKeyboard.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let caretTrailingEdge = hideKeyboard.frame.maxX

        line.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).doubleTap()
        XCTAssertTrue(app.buttons["Bold"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertTrue(hideKeyboard.isHittable)
        XCTAssertEqual(hideKeyboard.frame.maxX, caretTrailingEdge, accuracy: 1)
        hideKeyboard.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
    }

    func testShowingDraftBarKeepsFirstLineBelowDraftStatus() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let app = application.launch(scenario: .longDescriptionEditor).openTask("UI Test: Review overdue").app
        let description = app.staticTexts["Start of the description"]
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        description.tap()

        let webView = app.webViews.firstMatch
        let firstLine = webView.staticTexts["Start of the description"]
        XCTAssertTrue(firstLine.waitForExistence(timeout: 5))
        firstLine.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Hide Keyboard"].waitForExistence(timeout: 5))
        webView.textViews.firstMatch.typeText("!")

        let status = app.staticTexts["descriptionEditor.draftStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        let editedLine = webView.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Start of the descript"),
        ).firstMatch
        XCTAssertTrue(editedLine.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertGreaterThanOrEqual(editedLine.frame.minY, status.frame.maxY)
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
        editor.typeText("Saved from the ")
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        editor.typeText("sheet")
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
        openDiscardConfirmation(in: app).buttons["Discard Draft"].tap()
        let restored = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Saved from the sheet"), object: editor,
        )
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["Discard Draft"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
    }

    func testClosingWithTheFirstEditKeepsItAsADraft() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch(scenario: .descriptionEditor)
        today.assertFixtureVisible()
        let app = today.openTask("UI Test: Plan today").app
        let addDescription = app.buttons["Add description..."]
        XCTAssertTrue(addDescription.waitForExistence(timeout: 5))
        addDescription.tap()

        let editor = app.webViews.firstMatch.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.typeText("A")
        app.navigationBars["Edit Description"].buttons["Cancel"].tap()
        let keepDraft = app.buttons["Keep Draft"]
        XCTAssertTrue(keepDraft.waitForExistence(timeout: 5))
        keepDraft.tap()

        let continueDraft = app.buttons["Continue"]
        XCTAssertTrue(continueDraft.waitForExistence(timeout: 5))
        continueDraft.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertEqual(editor.value as? String, "A")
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

    func testRepeatedChecklistIndentAndOutdentKeepFormattingPanelOpen() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let app = application.launch().openTask("UI Test: Plan today").app
        let description = app.staticTexts["Draft agenda"]
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        description.tap()

        let item = app.webViews.firstMatch.staticTexts["Send agenda"]
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        item.tap()
        let formatting = app.buttons["descriptionEditor.openFormatting"]
        XCTAssertTrue(formatting.waitForExistence(timeout: 5))
        formatting.tap()

        let indent = app.buttons["descriptionEditor.formatCommand.indent"]
        let outdent = app.buttons["descriptionEditor.formatCommand.outdent"]
        let draftStatus = app.staticTexts["descriptionEditor.draftStatus"]
        XCTAssertTrue(indent.waitForExistence(timeout: 5))
        for _ in 0 ..< 4 {
            XCTAssertTrue(indent.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            indent.tap()
            XCTAssertTrue(draftStatus.waitForExistence(timeout: 5))
            XCTAssertTrue(outdent.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            outdent.tap()
            XCTAssertTrue(draftStatus.waitForNonExistence(timeout: 5))
        }

        XCTAssertTrue(app.buttons["Close Formatting"].isHittable)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
    }

    func testFormattingKeepsTheEditedParagraphInPlaceWhenTheDraftBarAppearsAndDisappears() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let app = application.launch(scenario: .longDescriptionEditor).openTask("UI Test: Review overdue").app
        let description = app.staticTexts["Start of the description"]
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        description.tap()

        let webView = app.webViews.firstMatch
        let text = "Paragraph 32 in a long description."
        let paragraph = webView.staticTexts[text]
        for _ in 0 ..< 12 where !paragraph.isHittable {
            webView.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(paragraph.isHittable)
        webView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).press(
            forDuration: 0, thenDragTo: webView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)),
        )
        paragraph.tap()
        let formatting = app.buttons["descriptionEditor.openFormatting"]
        XCTAssertTrue(formatting.waitForExistence(timeout: 5))
        formatting.tap()

        let title = app.buttons["Title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let previousLine = webView.staticTexts["Paragraph 31 in a long description."]
        XCTAssertTrue(previousLine.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let originalY = previousLine.frame.minY
        let status = app.staticTexts["descriptionEditor.draftStatus"]
        XCTAssertFalse(status.exists)

        title.tap()

        XCTAssertTrue(title.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(previousLine.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(previousLine.frame.minY, originalY, accuracy: 12)
        let formattedY = previousLine.frame.minY

        let body = app.buttons["Body"]
        if !body.isHittable {
            title.swipeLeft()
        }
        XCTAssertTrue(body.wait(for: \.isHittable, toEqual: true, timeout: 5))
        body.tap()

        XCTAssertTrue(body.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(status.waitForNonExistence(timeout: 5))
        XCTAssertTrue(previousLine.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(previousLine.frame.minY, formattedY, accuracy: 3)
        XCTAssertEqual(previousLine.frame.minY, originalY, accuracy: 12)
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

        chooseTableAction("Move Left", from: "Column Actions", in: app)
        chooseTableAction("Move Right", from: "Column Actions", in: app)
        chooseTableAction("Insert Below", from: "Row Actions", in: app)

        let tableOptions = app.buttons["Table Options"]
        tableOptions.tap()
        let firstRowAsHeader = app.descendants(matching: .any).matching(identifier: "First Row as Header").firstMatch
        XCTAssertTrue(firstRowAsHeader.waitForExistence(timeout: 5))
        XCTAssertLessThan(firstRowAsHeader.frame.minY, app.buttons["Add Row Above"].firstMatch.frame.minY)
        XCTAssertLessThan(firstRowAsHeader.frame.minY, app.buttons["Add Column to the Left"].firstMatch.frame.minY)
        XCTAssertFalse(app.buttons["Toggle Header Column"].exists)
        for move in ["Move Row Up", "Move Row Down", "Move Column Left", "Move Column Right"] {
            XCTAssertTrue(app.buttons[move].firstMatch.exists, move)
        }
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

    func testAppendingRowsKeepsTheBottomButtonAboveTheToolbar() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let app = application.launch(scenario: .descriptionEditor).openTask("UI Test: Plan today").app
        app.buttons["Add description..."].tap()

        let insert = app.buttons["descriptionEditor.insert"]
        XCTAssertTrue(insert.wait(for: \.isHittable, toEqual: true, timeout: 10))
        insert.tap()
        let insertTable = app.buttons["Table"].firstMatch
        XCTAssertTrue(insertTable.waitForExistence(timeout: 5))
        insertTable.tap()

        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        let toolbarButton = app.buttons["Hide Keyboard"]
        let appendRow = app.webViews.firstMatch.buttons["Append Row"]
        for index in 0 ..< 16 {
            XCTAssertTrue(appendRow.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertLessThan(appendRow.frame.midY, toolbarButton.frame.minY, "Before adding row \(index + 1)")
            appendRow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertLessThan(appendRow.frame.midY, toolbarButton.frame.minY)
        XCTAssertTrue(keyboard.exists)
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

    private func openDiscardConfirmation(in app: XCUIApplication) -> XCUIElement {
        let discardDraft = app.buttons["Discard Draft"]
        XCTAssertTrue(discardDraft.wait(for: \.isHittable, toEqual: true, timeout: 5))
        discardDraft.tap()
        let confirmation = app.alerts["Discard This Draft?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        return confirmation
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

    func testDelayedDescriptionImageKeepsCaretAboveKeyboard() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let app = application.launch(scenario: .delayedDescriptionImage).openTask("UI Test: Review overdue").app
        let description = app.staticTexts["Text with a delayed attachment"]
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        description.tap()

        let web = app.webViews.firstMatch
        let paragraph = web.staticTexts["Text below the image"]
        XCTAssertTrue(paragraph.wait(for: \.isHittable, toEqual: true, timeout: 5))
        paragraph.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))

        let preview = web.images["Portrait attachment"]
        XCTAssertFalse(preview.exists, "The keyboard must be open before the preview arrives.")
        let before = paragraph.frame.minY
        XCTAssertTrue(preview.waitForExistence(timeout: 12))

        let toolbar = app.buttons["Hide Keyboard"]
        XCTAssertTrue(keyboard.exists)
        XCTAssertEqual(paragraph.frame.minY, before, accuracy: 3)
        XCTAssertLessThanOrEqual(paragraph.frame.maxY, toolbar.frame.minY)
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

    func testResumedDraftSurvivesCancelingDiscardAndCanThenBeDiscarded() {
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
        editor.typeText("Draft across relaunch\nSecond line")
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertEqual(status.label, "Draft saved on this iPhone")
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
        let draft = "Draft across relaunch\n\nSecond line"
        XCTAssertEqual(editor.value as? String, draft)
        XCTAssertTrue(status.label.hasPrefix("Draft from"))

        let firstLine = app.webViews.firstMatch.staticTexts["Draft across relaunch"]
        firstLine.coordinate(withNormalizedOffset: CGVector(dx: -0.05, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))

        let confirmation = openDiscardConfirmation(in: app)
        confirmation.buttons["Keep Editing"].tap()
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, draft)
        XCTAssertTrue(status.label.hasPrefix("Draft from"))

        // Typing without tapping the document again checks that the caret stayed on the first line.
        editor.typeText("!")
        XCTAssertEqual(editor.value as? String, "!" + draft)
        XCTAssertTrue(status.wait(for: \.label, toEqual: "Draft saved on this iPhone", timeout: 5))

        openDiscardConfirmation(in: app).buttons["Discard Draft"].tap()
        XCTAssertTrue(sheet.exists)
        XCTAssertTrue(status.waitForNonExistence(timeout: 5))
        XCTAssertFalse(sheet.buttons["Save"].isEnabled)
        sheet.buttons["Cancel"].tap()
        XCTAssertTrue(addDescription.waitForExistence(timeout: 5))
        XCTAssertTrue(draftRow.waitForNonExistence(timeout: 5))
    }
}

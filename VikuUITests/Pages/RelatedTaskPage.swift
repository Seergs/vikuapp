import XCTest

/// Creating the other side of a relation from a task's context menu.
@MainActor
struct RelatedTaskPage {
    let app: XCUIApplication

    /// Opens the task's menu and picks Subtask, leaving the task picker on screen.
    func openSubtaskPicker(for title: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.staticTexts.matching(
            NSPredicate(format: "label == %@ AND identifier ENDSWITH '.title'", title),
        ).firstMatch
        let card = row.waitForExistence(timeout: 5) ? row : app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", title),
        ).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), file: file, line: line)
        card.press(forDuration: 1)
        let addRelation = app.buttons["Add Relation"]
        XCTAssertTrue(addRelation.waitForExistence(timeout: 5), file: file, line: line)
        addRelation.tap()
        let subtask = app.buttons["Subtasks"]
        XCTAssertTrue(subtask.waitForExistence(timeout: 5), file: file, line: line)
        subtask.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5), file: file, line: line)
    }

    /// Types a title nothing matches and continues to Quick Add.
    func create(_ title: String, file: StaticString = #filePath, line: UInt = #line) -> QuickAddPage {
        search.tap()
        search.typeText(title)
        let create = app.buttons["Create \"\(title)\" as new task"]
        XCTAssertTrue(create.waitForExistence(timeout: 5), file: file, line: line)
        create.tap()
        let quickAdd = QuickAddPage(app: app)
        quickAdd.assertVisible(file: file, line: line)
        quickAdd.assertTitle(title, file: file, line: line)
        return quickAdd
    }

    private var search: XCUIElement {
        app.searchFields["Search or create task..."]
    }
}

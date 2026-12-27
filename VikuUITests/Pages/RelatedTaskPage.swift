import XCTest

/// Creating the other side of a relation from a task's context menu.
@MainActor
struct RelatedTaskPage {
    let app: XCUIApplication

    /// Opens the task's menu and selects a relation type.
    func openPicker(
        for title: String, kind: String = "Subtasks", file: StaticString = #filePath, line: UInt = #line,
    ) {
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
        let relationKind = app.buttons[kind]
        XCTAssertTrue(relationKind.waitForExistence(timeout: 5), file: file, line: line)
        relationKind.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5), file: file, line: line)
    }

    func searchForTask(_ title: String) {
        search.tap()
        search.typeText(title)
    }

    func candidate(titled title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    func assertLinkedTaskIsDisabled(
        _ title: String, kinds: String, file: StaticString = #filePath, line: UInt = #line,
    ) {
        let linkedTask = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", title, "Already linked (\(kinds))"),
        ).firstMatch
        XCTAssertTrue(linkedTask.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertFalse(linkedTask.isEnabled, file: file, line: line)
    }

    /// Types a title nothing matches and continues to Quick Add.
    func create(_ title: String, file: StaticString = #filePath, line: UInt = #line) -> QuickAddPage {
        searchForTask(title)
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

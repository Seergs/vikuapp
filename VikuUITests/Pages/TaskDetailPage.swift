import XCTest

@MainActor
struct TaskDetailPage {
    let app: XCUIApplication

    private var completion: XCUIElement {
        app.buttons["taskDetail.completion"]
    }

    func assertTaskTitle(_ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        let title = app.staticTexts["taskDetail.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), file: file, line: line)
        XCTAssertEqual(title.label, expected, file: file, line: line)
    }

    func assertNavigationMetadata(priority: String, file: StaticString = #filePath, line: UInt = #line) {
        let dueDate = app.buttons["taskDetail.dueDate"]
        XCTAssertTrue(dueDate.waitForExistence(timeout: 5), file: file, line: line)
        // ICU uses a narrow no-break space before AM/PM on some OS versions.
        let dueDateValue = (dueDate.value as? String)?.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        XCTAssertEqual(dueDateValue, "Today, 12:00 PM", file: file, line: line)
        let priorityRow = app.buttons["taskDetail.priority"]
        XCTAssertTrue(priorityRow.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertEqual(priorityRow.value as? String, priority, file: file, line: line)
        let labels = app.buttons["taskDetail.labels"]
        XCTAssertTrue(labels.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertEqual(labels.value as? String, "UI Test Navigation", file: file, line: line)
    }

    /// Edits the title in place and commits it with the toolbar checkmark.
    func rename(to newTitle: String, file: StaticString = #filePath, line: UInt = #line) {
        let title = app.staticTexts["taskDetail.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), file: file, line: line)
        let current = title.label
        title.tap()
        let field = app.descendants(matching: .any)["taskDetail.titleField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), file: file, line: line)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + newTitle)
        let finish = app.buttons["taskDetail.finishEditing"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5), file: file, line: line)
        finish.tap()
        assertTaskTitle(newTitle, file: file, line: line)
    }

    func selectLowPriority(file: StaticString = #filePath, line: UInt = #line) {
        let priority = app.buttons["taskDetail.priority"]
        XCTAssertTrue(priority.waitForExistence(timeout: 5), file: file, line: line)
        priority.tap()
        let low = app.buttons["taskDetail.priority.1"]
        XCTAssertTrue(low.waitForExistence(timeout: 5), file: file, line: line)
        low.tap()
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Low'"), object: priority)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed, file: file, line: line)
    }

    func openDuplicateComposer(file: StaticString = #filePath, line: UInt = #line) -> DuplicateTaskPage {
        let more = app.buttons["taskDetail.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), file: file, line: line)
        more.tap()
        let duplicate = app.buttons["Duplicate Task"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5), file: file, line: line)
        duplicate.tap()
        return DuplicateTaskPage(app: app)
    }

    func completeTask(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(completion.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertEqual(completion.label, "Mark as Done", file: file, line: line)
        completion.tap()
        XCTAssertTrue(
            completion.wait(for: \.label, toEqual: "Mark as Not Done", timeout: 5),
            file: file, line: line,
        )
    }

    func checkDescriptionItem(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let item = app.buttons[title]
        XCTAssertTrue(item.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertEqual(item.value as? String, "Unchecked", file: file, line: line)
        item.tap()
        let checked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Checked'"), object: item)
        XCTAssertEqual(XCTWaiter.wait(for: [checked], timeout: 5), .completed, file: file, line: line)
    }

    func backToSearch(file: StaticString = #filePath, line: UInt = #line) -> SearchPage {
        close(file: file, line: line)
        let page = SearchPage(app: app)
        page.assertVisible(file: file, line: line)
        return page
    }

    func backToToday(file: StaticString = #filePath, line: UInt = #line) -> TodayPage {
        close(file: file, line: line)
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5), file: file, line: line)
        return TodayPage(app: app)
    }

    private func close(file: StaticString, line: UInt) {
        let close = app.buttons["taskDetail.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5), file: file, line: line)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), file: file, line: line)
    }
}

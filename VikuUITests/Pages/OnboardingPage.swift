import XCTest

/// The onboarding flow shown before any account exists.
@MainActor
struct OnboardingPage {
    let app: XCUIApplication

    func assertVisible(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            app.staticTexts["Welcome to Viku"].waitForExistence(timeout: 15), file: file, line: line,
        )
    }

    /// Goes through the flow like a person would: the address, then the API
    /// token offered under the instance sign-in, then the connection name.
    /// The instance's own sign-in page runs in a system browser session that
    /// UI tests can't drive, so the token is the way in here.
    @discardableResult
    func connect(
        name: String, url: URL, token: String,
        file: StaticString = #filePath, line: UInt = #line,
    ) -> TodayPage {
        assertVisible(file: file, line: line)
        app.buttons["Connect my server"].tap()
        enterAddress(url, file: file, line: line)

        XCTAssertTrue(
            app.buttons["onboarding.continueInVikunja"].waitForExistence(timeout: 5),
            "The instance sign-in wasn't offered for the address", file: file, line: line,
        )
        app.buttons["Use an API token"].tap()
        type(token, into: app.secureTextFields["API token"], file: file, line: line)
        app.buttons["Log in"].tap()

        let nameField = app.textFields["onboarding.connectionName"]
        if !nameField.waitForExistence(timeout: 20) {
            let error = app.staticTexts["onboarding.signInError"]
            let message = error.exists ? error.label : "no error message"
            XCTFail("Signing in did not reach the confirmation (\(message))", file: file, line: line)
        }
        nameField.tap()
        let suggestion = nameField.value as? String ?? ""
        nameField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: suggestion.count) + name)
        let start = app.buttons["Get started"]
        XCTAssertTrue(wait(for: start, matching: "enabled == true", timeout: 20), file: file, line: line)
        start.tap()

        XCTAssertTrue(
            app.tabBars.buttons["Home"].waitForExistence(timeout: 20),
            "Finishing onboarding did not open Home", file: file, line: line,
        )
        return TodayPage(app: app)
    }

    private func enterAddress(_ url: URL, file: StaticString, line: UInt) {
        if url.scheme == "http" {
            let scheme = app.buttons["onboarding.serverScheme"]
            XCTAssertTrue(scheme.waitForExistence(timeout: 5), file: file, line: line)
            scheme.tap()
            app.buttons["http://"].firstMatch.tap()
        }
        let address = url.absoluteString.replacingOccurrences(
            of: "^https?://", with: "", options: .regularExpression,
        )
        type(address, into: app.textFields["onboarding.serverURL"], file: file, line: line)

        let next = app.buttons["Continue"]
        XCTAssertTrue(
            wait(for: next, matching: "enabled == true", timeout: 15),
            "The server wasn't found at \(url.absoluteString)", file: file, line: line,
        )
        next.tap()
    }

    private func type(_ text: String, into field: XCUIElement, file: StaticString, line: UInt) {
        XCTAssertTrue(field.waitForExistence(timeout: 5), file: file, line: line)
        field.tap()
        field.typeText(text)
    }

    private func wait(for element: XCUIElement, matching format: String, timeout: TimeInterval = 10) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}

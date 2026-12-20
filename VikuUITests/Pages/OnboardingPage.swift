import XCTest

/// The "Connect your instance" screen shown before any account exists.
@MainActor
struct OnboardingPage {
    let app: XCUIApplication

    func assertVisible(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            app.staticTexts["Connect your instance"].waitForExistence(timeout: 15), file: file, line: line,
        )
    }

    /// Fills the form like a person would: name and address, the insecure
    /// toggle for `http://`, a connection test so the server's sign-in
    /// methods are confirmed, then username and password.
    @discardableResult
    func connect(
        name: String, url: URL, username: String, password: String,
        file: StaticString = #filePath, line: UInt = #line,
    ) -> TodayPage {
        assertVisible(file: file, line: line)
        type(name, into: app.textFields["onboarding.displayName"], file: file, line: line)
        type(url.absoluteString, into: app.textFields["onboarding.url"], file: file, line: line)

        if url.scheme == "http" {
            allowInsecureConnection(file: file, line: line)
        }

        let testConnection = app.buttons["onboarding.testConnection"]
        XCTAssertTrue(testConnection.waitForExistence(timeout: 5), file: file, line: line)
        testConnection.tap()
        let status = app.staticTexts["onboarding.status"]
        XCTAssertTrue(
            status.waitForExistence(timeout: 15), "No connection test result was shown", file: file, line: line,
        )
        XCTAssertEqual(status.label, "Connection successful.", file: file, line: line)

        let passwordMethod = app.buttons["authMethod.password"]
        XCTAssertTrue(passwordMethod.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(
            wait(for: passwordMethod, matching: "isEnabled == true"),
            "Username & Password stayed unavailable after a successful connection test", file: file, line: line,
        )
        passwordMethod.tap()

        type(username, into: app.textFields["onboarding.username"], file: file, line: line)
        type(password, into: app.secureTextFields["onboarding.password"], file: file, line: line)

        let save = app.buttons["onboarding.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), file: file, line: line)
        save.tap()

        let home = app.tabBars.buttons["Home"]
        if !home.waitForExistence(timeout: 20) {
            let message = status.exists ? status.label : "no status message"
            XCTFail("Saving the connection did not open Home (\(message))", file: file, line: line)
        }
        return TodayPage(app: app)
    }

    private func allowInsecureConnection(file: StaticString, line: UInt) {
        let toggle = app.switches["onboarding.allowInsecureConnection"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), file: file, line: line)
        // A SwiftUI toggle row only flips when its switch itself is tapped.
        let control = toggle.switches.firstMatch
        (control.exists ? control : toggle).tap()
        XCTAssertTrue(wait(for: toggle, matching: "value == '1'"), file: file, line: line)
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

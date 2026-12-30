import XCTest

@MainActor
final class AddConnectionTests: XCTestCase {
    func testHoldingProfileOpensConnectionsAboveTheCurrentTab() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        application.launch().assertFixtureVisible()
        let app = application.app
        let profile = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 5))
        profile.press(forDuration: 0.8)
        XCTAssertTrue(app.navigationBars["Connections"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Connections"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Home"].isSelected)
    }

    func testBackAndCloseReturnToConnectionsAndClearTheDraft() {
        continueAfterFailure = false
        let application = UITestApp()
        application.launch().assertFixtureVisible()
        let app = application.app

        openConnections(in: app)
        openAddConnection(in: app)
        let back = app.navigationBars.buttons.matching(NSPredicate(format: "label != %@", "Close")).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(app.buttons["Add Connection"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))

        openAddConnection(in: app)
        findFixtureServer(in: app)
        XCTAssertTrue(app.textFields["Username or email"].waitForExistence(timeout: 5))
        app.buttons["Close"].tap()

        let add = app.buttons["Add Connection"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Edit UI Test Account"].exists)
        let activeAccount = app.buttons.containing(.staticText, identifier: "UI Test Account").firstMatch
        XCTAssertEqual(activeAccount.value as? String, "ACTIVE")
        add.tap()
        let address = app.textFields["onboarding.serverURL"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        XCTAssertNotEqual(address.value as? String, "ui-testing.invalid")
    }

    func testLegacySignInVerifiesAndActivatesTheNewConnection() {
        continueAfterFailure = false
        let application = UITestApp()
        application.launch(
            scenario: .capabilityLimited, additionalArguments: ["-UITestAllowAddingAccounts"],
        ).assertFixtureVisible()
        let app = application.app

        openConnections(in: app)
        openAddConnection(in: app)
        findFixtureServer(in: app)
        XCTAssertFalse(app.buttons["onboarding.continueInVikunja"].exists)

        let username = app.textFields["Username or email"]
        XCTAssertTrue(username.waitForExistence(timeout: 5))
        username.tap()
        username.typeText("uitester")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("fixture-password")
        app.buttons["Log in"].tap()

        let code = app.textFields["onboarding.verificationCode"]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        code.tap()
        code.typeText("123456")
        app.buttons["Verify"].tap()

        let name = app.textFields["onboarding.connectionName"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        let suggestion = name.value as? String ?? ""
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: suggestion.count) + "New Vikunja")

        let start = app.buttons["Get started"]
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "enabled == true"), object: start,
            )], timeout: 15),
            .completed,
        )
        start.tap()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 10))
        _ = AppPage(app: app).showSettings()
        XCTAssertTrue(app.staticTexts["New Vikunja"].waitForExistence(timeout: 5))
        app.buttons["Change"].tap()
        XCTAssertTrue(app.buttons["Edit UI Test Account"].waitForExistence(timeout: 5))
        let newConnection = app.buttons["Edit New Vikunja"]
        XCTAssertTrue(newConnection.exists)
        newConnection.tap()
        assertPasswordReauthentication(in: app)
        assertTokenAlternative(in: app)
    }

    private func assertPasswordReauthentication(in app: XCUIApplication) {
        let reauthenticate = app.buttons["connection.reauthenticate"]
        XCTAssertTrue(reauthenticate.waitForExistence(timeout: 5))
        reauthenticate.tap()
        let host = app.staticTexts["connection.reauthentication.host"]
        let sheet = app.navigationBars.containing(.staticText, identifier: "connection.reauthentication.host")
            .firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertEqual(host.label, "ui-testing.invalid")
        let username = app.textFields["Username or email"]
        XCTAssertTrue(username.exists)
        XCTAssertEqual(username.value as? String, "uitester")
        let password = app.secureTextFields["Password"]
        XCTAssertTrue(password.exists)
        XCTAssertFalse(app.buttons["Sign In"].isEnabled)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("fixture-password")
        app.buttons["Sign In"].tap()

        let code = app.textFields["Two-Factor Code"]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        code.tap()
        code.typeText("000000")
        app.buttons["Sign In"].tap()
        XCTAssertTrue(app.staticTexts["Incorrect code. Try a new code from your authenticator app."]
            .waitForExistence(timeout: 5))
        XCTAssertTrue(code.exists)
        sheet.buttons["Cancel"].tap()
    }

    private func assertTokenAlternative(in app: XCUIApplication) {
        let alternate = app.buttons["connection.alternativeSignIn"]
        XCTAssertTrue(alternate.waitForExistence(timeout: 5))
        alternate.tap()
        let tokenMethod = app.buttons["API Token"]
        XCTAssertTrue(tokenMethod.waitForExistence(timeout: 5))
        tokenMethod.tap()

        let token = app.secureTextFields["API Token"]
        XCTAssertTrue(token.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Change Token"].exists)
        token.tap()
        token.typeText("vkj_fixture")
        app.buttons["Save"].tap()
        XCTAssertTrue(token.waitForNonExistence(timeout: 10))
    }

    func testServerWithOAuthOffersVikunjaSignInAndTheTokenFallback() {
        continueAfterFailure = false
        let application = UITestApp()
        application.launch(scenario: .oauthServer).assertFixtureVisible()
        let app = application.app

        openConnections(in: app)
        assertNoAlternateSignIn(in: app)
        openAddConnection(in: app)
        findFixtureServer(in: app)

        let continueInVikunja = app.buttons["onboarding.continueInVikunja"]
        XCTAssertTrue(continueInVikunja.waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["Username or email"].exists)
        app.buttons["Use an API token"].tap()
        XCTAssertTrue(app.secureTextFields["API token"].waitForExistence(timeout: 5))
        app.buttons["Sign in another way"].tap()
        XCTAssertTrue(continueInVikunja.waitForExistence(timeout: 5))
    }

    private func assertNoAlternateSignIn(in app: XCUIApplication) {
        let edit = app.buttons["Edit UI Test Account"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(app.staticTexts["connection.summary.version"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["connection.alternativeSignIn"].exists)
        app.navigationBars["Connection"].buttons["BackButton"].tap()
    }

    private func openConnections(in app: XCUIApplication) {
        _ = AppPage(app: app).showSettings()
        let change = app.buttons["Change"]
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        change.tap()
        XCTAssertTrue(app.navigationBars["Connections"].waitForExistence(timeout: 5))
    }

    private func openAddConnection(in app: XCUIApplication) {
        let add = app.buttons["Add Connection"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.staticTexts["Where is your Vikunja?"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Welcome to Viku"].exists)
    }

    private func findFixtureServer(in app: XCUIApplication) {
        let address = app.textFields["onboarding.serverURL"]
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        address.typeText("ui-testing.invalid")
        let next = app.buttons["Continue"]
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "enabled == true"), object: next,
            )], timeout: 10),
            .completed,
        )
        next.tap()
    }
}

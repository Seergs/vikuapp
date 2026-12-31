import XCTest

@MainActor
final class ConnectionIdentityTests: XCTestCase {
    func testExistingConnectionDisplaysAccountAndServerDetails() {
        continueAfterFailure = false
        let application = UITestApp()
        addTeardownBlock { @MainActor in application.terminate() }
        application.launch().assertFixtureVisible()
        _ = AppPage(app: application.app).showSettings()
        let app = application.app
        let connections = app.buttons["Change"]
        XCTAssertTrue(connections.waitForExistence(timeout: 5))
        connections.tap()
        editConnection("UI Test Account", in: app)
        XCTAssertTrue(app.navigationBars["Connection"].waitForExistence(timeout: 5))
        let address = app.staticTexts["connection.summary.address"]
        XCTAssertEqual(address.label, "ui-testing.invalid")
        let version = app.staticTexts["connection.summary.version"]
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        XCTAssertEqual(version.label, "Vikunja v2.4.0")
        XCTAssertLessThanOrEqual(address.frame.maxY, version.frame.minY)
        XCTAssertTrue(app.staticTexts["Account"].exists)
        XCTAssertTrue(app.staticTexts["@uitester"].waitForExistence(timeout: 5))
        let reauthenticate = app.buttons["connection.reauthenticate"]
        XCTAssertTrue(reauthenticate.exists)
        XCTAssertTrue(reauthenticate.isEnabled)
        XCTAssertEqual(reauthenticate.label, "Change Token")
        XCTAssertTrue(app.staticTexts["API token ui…0001"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Save Connection"].exists)
        XCTAssertTrue(app.staticTexts["To switch accounts or servers, add a new connection."].exists)
        XCTAssertFalse(app.secureTextFields.element.exists)
        let name = app.textFields["connection.name"]
        XCTAssertTrue(name.exists)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Connection details"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        name.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        name.typeText(" Renamed")
        XCTAssertTrue(app.staticTexts["UI Test Account Renamed"].waitForExistence(timeout: 5))
        app.navigationBars["Connection"].buttons["BackButton"].tap()
        editConnection("UI Test Account Renamed", in: app)

        assertTokenReplacement(in: app, reauthenticate: reauthenticate)

        app.scrollViews.firstMatch.swipeUp()
        XCTAssertEqual(app.staticTexts["connection.server.address"].label, "ui-testing.invalid")
        XCTAssertEqual(app.staticTexts["connection.server.version"].label, "v2.4.0")
        let delete = app.buttons["Delete Connection"]
        XCTAssertTrue(delete.isHittable)
        delete.tap()
        XCTAssertTrue(app.buttons["Remove Connection"].waitForExistence(timeout: 5))
    }

    func testSwipeCanRemoveAnInactiveConnectionAfterConfirmation() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        application.launch(scenario: .multiAccount).assertFixtureVisible()
        let app = application.app
        _ = AppPage(app: app).showSettings()
        app.buttons["Change"].tap()
        let row = app.buttons.containing(.staticText, identifier: "UI Test Second Account").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        app.buttons["Delete"].tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(row.exists)

        row.swipeLeft()
        app.buttons["Delete"].tap()
        app.alerts.buttons["Remove Connection"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        let active = app.buttons.containing(.staticText, identifier: "UI Test Account").firstMatch
        XCTAssertEqual(active.value as? String, "ACTIVE")
    }

    func testRemovingTheLastConnectionReturnsToOnboarding() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        application.launch().assertFixtureVisible()
        let app = application.app
        _ = AppPage(app: app).showSettings()
        app.buttons["Change"].tap()
        let row = app.buttons.containing(.staticText, identifier: "UI Test Account").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        app.buttons["Delete"].tap()
        let message = app.alerts.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "This is your only connection"),
        ).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        app.alerts.buttons["Remove Connection"].tap()

        XCTAssertTrue(app.buttons["Connect my server"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.tabBars.firstMatch.exists)
    }

    private func editConnection(_ name: String, in app: XCUIApplication) {
        let row = app.buttons.containing(.staticText, identifier: name).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        app.buttons["Edit"].tap()
    }

    func testExpiredConnectionShowsBannerBeforeTheNameSection() {
        continueAfterFailure = false
        let application = UITestApp()
        addTeardownBlock { @MainActor in application.terminate() }
        application.launch(scenario: .expiredConnection)
        let app = application.app
        let expiredAlert = app.alerts["Session Expired"]
        XCTAssertTrue(expiredAlert.waitForExistence(timeout: 10))
        expiredAlert.buttons["Sign In Again"].tap()

        let message = app.staticTexts["connection.expiredSession.message"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertEqual(
            message.label,
            "Your session expired. Your changes are saved here and sync when you sign in again.",
        )
        let version = app.staticTexts["connection.summary.version"]
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        XCTAssertLessThan(version.frame.maxY, message.frame.minY)
        XCTAssertLessThan(message.frame.maxY, app.staticTexts["connection.name.heading"].frame.minY)
        XCTAssertTrue(app.staticTexts["Session expired"].exists)
        XCTAssertTrue(app.buttons["connection.reauthenticate"].exists)
        let signIn = app.buttons["connection.expiredSession.signIn"]
        XCTAssertEqual(signIn.label, "Sign In")
        signIn.tap()
        XCTAssertTrue(app.secureTextFields["Password"].waitForExistence(timeout: 5))
    }

    private func assertTokenReplacement(in app: XCUIApplication, reauthenticate: XCUIElement) {
        XCTAssertTrue(reauthenticate.waitForExistence(timeout: 5))
        reauthenticate.tap()
        let tokenSheet = app.navigationBars.containing(.staticText, identifier: "connection.reauthentication.host")
            .firstMatch
        XCTAssertTrue(tokenSheet.waitForExistence(timeout: 5))
        let sheetHost = app.staticTexts["connection.reauthentication.host"]
        XCTAssertEqual(sheetHost.label, "ui-testing.invalid")
        let token = app.secureTextFields.firstMatch
        XCTAssertTrue(token.exists)
        XCTAssertEqual(token.value as? String, "vkj_...")
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("fixture-replacement-token")
        XCTAssertTrue(app.buttons["Save"].isEnabled)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["auth.feedback"].waitForExistence(timeout: 5))
        tokenSheet.buttons["Cancel"].tap()
        XCTAssertTrue(tokenSheet.waitForNonExistence(timeout: 10))
    }
}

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
        let edit = app.buttons["Edit UI Test Account"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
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
        let renamed = app.buttons["Edit UI Test Account Renamed"]
        XCTAssertTrue(renamed.waitForExistence(timeout: 5))
        renamed.tap()

        assertTokenReplacement(in: app, reauthenticate: reauthenticate)

        app.scrollViews.firstMatch.swipeUp()
        XCTAssertEqual(app.staticTexts["connection.server.address"].label, "ui-testing.invalid")
        XCTAssertEqual(app.staticTexts["connection.server.version"].label, "v2.4.0")
        let delete = app.buttons["Delete Connection"]
        XCTAssertTrue(delete.isHittable)
        delete.tap()
        XCTAssertTrue(app.buttons["Remove Connection"].waitForExistence(timeout: 5))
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

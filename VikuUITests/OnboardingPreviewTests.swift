import XCTest

@MainActor
final class OnboardingPreviewTests: XCTestCase {
    func testPreviewSupportsForwardNavigationBackAndFinish() async throws {
        continueAfterFailure = false
        let application = UITestApp(controlled: true)
        application.launch(additionalArguments: ["-UITestAllowAddingAccounts"]).assertFixtureVisible()
        let control = try XCTUnwrap(application.control)
        try await control.setFault(.serverInfo, delayMilliseconds: 4000)
        let app = application.app
        _ = openPreview(in: app)

        let continueButton = app.buttons["Continue"]
        assertWelcome(in: app)

        app.buttons["Connect my server"].tap()
        XCTAssertTrue(app.staticTexts["Where is your Vikunja?"].waitForExistence(timeout: 5))
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(continueButton.frame.maxY, keyboard.frame.minY)
        XCTAssertFalse(continueButton.isEnabled)
        let address = app.textFields["onboarding.serverURL"]
        let scheme = app.buttons["onboarding.serverScheme"]
        address.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertEqual(scheme.value as? String, "https://")
        address.typeText("ui-testing.invalid")
        XCTAssertEqual(address.value as? String, "ui-testing.invalid")
        XCTAssertFalse(continueButton.isEnabled)
        let searching = app.staticTexts["Looking for Vikunja at https://ui-testing.invalid"]
        let spinner = app.descendants(matching: .any)["onboarding.serverLookup"]
        XCTAssertTrue(searching.waitForExistence(timeout: 5))
        XCTAssertTrue(spinner.exists)
        let found = app.staticTexts["Vikunja found, Version 2.4.0"]
        XCTAssertTrue(found.waitForExistence(timeout: 7))
        XCTAssertTrue(continueButton.isEnabled)
        XCTAssertFalse(spinner.exists)

        try await control.setFault(.serverInfo)
        assertLookupFollowsProtocol(in: app)
        continueButton.tap()
        XCTAssertTrue(app.staticTexts["Sign in"].waitForExistence(timeout: 5))

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["Where is your Vikunja?"].waitForExistence(timeout: 5))
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertEqual(address.value as? String, "ui-testing.invalid")
        continueButton.tap()
        XCTAssertTrue(app.staticTexts["Sign in"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["ui-testing.invalid"].exists)
        XCTAssertTrue(app.buttons["Continue with Test SSO"].exists)
        try await control.setFault(.readProjects, delayMilliseconds: 4000)
        signInWithPassword(in: app)
        XCTAssertTrue(app.staticTexts["Fetching your tasks…"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Get started"].isEnabled)
        assertConfirmation(in: app)
        renameConnectionAndStart(in: app)
    }

    func testOIDCOnlyServerOffersAnAPITokenAndCanStartAfterSyncFails() async throws {
        continueAfterFailure = false
        let application = UITestApp(controlled: true)
        application.launch(
            scenario: .oidcOnly, additionalArguments: ["-UITestAllowAddingAccounts"],
        ).assertFixtureVisible()
        let control = try XCTUnwrap(application.control)
        try await control.setFault(.readProjects, failure: .unavailable)
        let app = application.app
        _ = openPreview(in: app)

        app.buttons["Connect my server"].tap()
        let address = app.textFields["onboarding.serverURL"]
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        address.typeText("ui-testing.invalid")
        XCTAssertTrue(app.staticTexts["Vikunja found, Version 2.4.0"].waitForExistence(timeout: 5))
        app.buttons["Continue"].tap()

        XCTAssertTrue(app.buttons["Continue with Test SSO"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["Username or email"].exists)
        XCTAssertFalse(app.secureTextFields["Password"].exists)
        XCTAssertFalse(app.buttons["Log in"].exists)
        let providerButton = app.buttons["Continue with Test SSO"]
        let useToken = app.buttons["Use an API token"]
        useToken.tap()
        XCTAssertFalse(providerButton.exists)
        XCTAssertEqual(
            app.staticTexts["onboarding.apiTokenPath"].label,
            "Paste a token created in Vikunja, Settings, API Tokens.",
        )
        XCTAssertTrue(app.staticTexts["Not the recommended option"].exists)
        app.buttons["Sign in another way"].tap()
        XCTAssertTrue(providerButton.waitForExistence(timeout: 5))
        XCTAssertFalse(app.secureTextFields["API token"].exists)

        useToken.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let token = app.secureTextFields["API token"]
        let invalidToken = "bad-token"
        token.typeText(invalidToken)
        app.buttons["Log in"].tap()
        XCTAssertTrue(app.staticTexts[
            "This token is invalid or has expired. Create a new one in Vikunja.",
        ].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["That server rejected the request."].exists)

        token.tap()
        token.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: invalidToken.count))
        token.typeText("vkj_fixture")
        app.buttons["Log in"].tap()
        XCTAssertTrue(app.staticTexts["Hello, Taylor!"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sync pending"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["You're all set"].exists)
        let start = app.buttons["Get started"]
        XCTAssertTrue(start.isHittable)
        try await control.setFault(.readProjects)
        start.tap()
        XCTAssertTrue(app.buttons["Home"].firstMatch.waitForExistence(timeout: 5))
    }

    func testWelcomeScrollsAtAccessibilityTextSize() {
        continueAfterFailure = false
        let application = UITestApp(presentation: .init(textSize: .accessibilityExtraExtraExtraLarge))
        application.launch()
        let app = application.app
        _ = openPreview(in: app)

        let connect = app.buttons["Connect my server"]
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        XCTAssertTrue(connect.isHittable)

        let lastBenefit = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", "List and Kanban"),
        ).firstMatch
        for _ in 0 ..< 6 where !lastBenefit.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(lastBenefit.isHittable)
        XCTAssertTrue(connect.isHittable)
        connect.tap()
        XCTAssertTrue(app.staticTexts["Where is your Vikunja?"].waitForExistence(timeout: 5))
    }

    private func assertConfirmation(in app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Hello, Taylor!"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Connected to ui-testing.invalid"].exists)
        let start = app.buttons["Get started"]
        let progress = app.progressIndicators["onboarding.confirmationProgress"]
        let observedAnimation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard progress.exists, let value = progress.value as? String, value != "100%" else { return false }
            XCTAssertFalse(start.isEnabled)
            return true
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [observedAnimation], timeout: 15), .completed)
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: start)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
        XCTAssertEqual(progress.value as? String, "100%")
        XCTAssertTrue(app.staticTexts["2 projects, 2 tasks"].exists)
        XCTAssertTrue(start.isHittable)
    }

    private func assertLookupFollowsProtocol(in app: XCUIApplication) {
        let address = app.textFields["onboarding.serverURL"]
        let scheme = app.buttons["onboarding.serverScheme"]
        let continueButton = app.buttons["Continue"]
        selectProtocol("http://", in: app)
        XCTAssertEqual(scheme.value as? String, "http://")
        XCTAssertTrue(app.staticTexts[
            "Traffic to this instance won't be encrypted. Only use http on a trusted local network.",
        ].exists)
        XCTAssertEqual(address.value as? String, "ui-testing.invalid")
        let failure = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@", "We couldn’t find Vikunja at that address",
        )).firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        XCTAssertFalse(continueButton.isEnabled)
        app.buttons["onboarding.retryServerLookup"].tap()
        XCTAssertTrue(app.staticTexts["Looking for Vikunja at http://ui-testing.invalid"].waitForExistence(timeout: 1))
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        selectProtocol("https://", in: app)
        XCTAssertEqual(scheme.value as? String, "https://")
        XCTAssertEqual(address.value as? String, "ui-testing.invalid")
        XCTAssertTrue(app.staticTexts["Vikunja found, Version 2.4.0"].waitForExistence(timeout: 5))
    }

    private func renameConnectionAndStart(in app: XCUIApplication) {
        let name = app.textFields["onboarding.connectionName"]
        let start = app.buttons["Get started"]
        XCTAssertEqual(name.value as? String, "Ui Testing")
        XCTAssertTrue(app.staticTexts["This is how it appears in Settings and when you switch connections."].exists)
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Ui Testing".count))
        XCTAssertFalse(start.isEnabled)
        name.typeText("My Vikunja")
        XCTAssertTrue(start.isEnabled)
        start.tap()
        XCTAssertTrue(app.buttons["Home"].firstMatch.waitForExistence(timeout: 5))
    }

    private func selectProtocol(_ value: String, in app: XCUIApplication) {
        app.buttons["onboarding.serverScheme"].tap()
        app.buttons[value].firstMatch.tap()
    }

    private func assertWelcome(in app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Welcome to Viku"].waitForExistence(timeout: 5))
        // The screen fills in from top to bottom, so wait for its last part first.
        XCTAssertTrue(app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", "List and Kanban"),
        ).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Review the budget, Work, Today"].exists)
        XCTAssertTrue(app.staticTexts["Buy paint, Home, Tomorrow"].exists)
        let completedTask = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ AND value == %@", "Call the dentist, Personal, Yesterday", "Completed"),
        ).firstMatch
        XCTAssertTrue(completedTask.exists)
        XCTAssertTrue(app.staticTexts["To get started, all you need is your server address and your account."].exists)
    }

    private func signInWithPassword(in app: XCUIApplication) {
        let username = app.textFields["Username or email"]
        let password = app.secureTextFields["Password"]
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        username.typeText("uitester")
        password.tap()
        let wrongPassword = "wrong"
        password.typeText(wrongPassword)
        app.buttons["Log in"].tap()

        let error = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@", "Incorrect username or password. If you forgot your password",
        )).firstMatch
        let messageIsVisible = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"), object: error,
        )
        XCTAssertEqual(XCTWaiter.wait(for: [messageIsVisible], timeout: 5), .completed)
        password.tap()
        password.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: wrongPassword.count))
        password.typeText("fixture-password")
        app.buttons["Log in"].tap()

        XCTAssertTrue(app.staticTexts["Two-step verification"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(username.isHittable)
        XCTAssertTrue(app.staticTexts["Verification code"].exists)
        XCTAssertTrue(app.buttons["onboarding.pasteVerificationCode"].exists)

        let codeField = app.textFields["onboarding.verificationCode"]
        let verify = app.buttons["Verify"]
        XCTAssertFalse(verify.isEnabled)
        codeField.tap()
        codeField.typeText("000000")
        verify.tap()
        XCTAssertTrue(app.staticTexts["Incorrect code. Try a new code from your app."].waitForExistence(timeout: 5))
        let thirdDigit = codeField.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.5))
        thirdDigit.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        codeField.typeText("7")
        XCTAssertEqual(codeField.value as? String, "007000")
        codeField.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertFalse(verify.isEnabled)
        app.buttons["Clear code"].tap()
        XCTAssertFalse(verify.isEnabled)
        codeField.tap()
        codeField.typeText("123456")
        verify.tap()
    }

    private func openPreview(in app: XCUIApplication) -> XCUIElement {
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()

        let preview = app.buttons["settings.onboardingPreview"]
        let tabBar = app.tabBars.firstMatch
        let visibleBottom = tabBar.exists ? tabBar.frame.minY : app.frame.maxY
        for _ in 0 ..< 8 where !preview.isHittable || preview.frame.midY >= visibleBottom {
            app.swipeUp()
        }
        XCTAssertTrue(preview.isHittable)
        preview.tap()
        return preview
    }
}

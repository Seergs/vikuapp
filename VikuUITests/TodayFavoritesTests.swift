import XCTest

@MainActor
final class TodayFavoritesTests: XCTestCase {
    func testExpandHideAndRestoreFavorites() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch(scenario: .todayFavorites)
        let app = application.app
        today.assertFixtureVisible()
        today.assertTaskVisible("UI Test: Undated favorite")
        XCTAssertFalse(app.staticTexts["task.remote.4.title"].exists)
        XCTAssertFalse(app.staticTexts["task.remote.5.title"].exists)

        let allFilter = app.buttons["home.filter.all"]
        let tip = app.staticTexts["Your favorite tasks appear here"]
        let heading = app.staticTexts["Favorites"]
        let firstFavorite = app.staticTexts["task.remote.2.title"]
        XCTAssertTrue(allFilter.exists)
        XCTAssertTrue(tip.waitForExistence(timeout: 5))
        XCTAssertLessThan(allFilter.frame.maxY, tip.frame.minY)
        XCTAssertTrue(heading.exists)
        XCTAssertLessThan(tip.frame.maxY, heading.frame.minY)
        XCTAssertLessThan(heading.frame.maxY, firstFavorite.frame.minY)

        let expansion = app.buttons["home.today.favorites.expansion"]
        XCTAssertTrue(expansion.waitForExistence(timeout: 5))
        XCTAssertEqual(expansion.label, "Show 1 more")
        expansion.tap()
        today.assertTaskVisible("UI Test: Another favorite")

        let hide = app.buttons["Hide from Today"]
        XCTAssertTrue(hide.waitForExistence(timeout: 5))
        hide.tap()
        today.assertTaskAbsent("UI Test: Undated favorite")
        today.assertFixtureVisible()

        let navigation = AppPage(app: app)
        _ = navigation.showSettings()
        let preference = app.switches["settings.todayFavorites"]
        XCTAssertTrue(preference.waitForExistence(timeout: 5))
        XCTAssertEqual(preference.value as? String, "0")
        let control = preference.switches.firstMatch
        (control.exists ? control : preference).tap()
        XCTAssertEqual(preference.value as? String, "1")
        navigation.showToday().assertTaskVisible("UI Test: Undated favorite")
        XCTAssertFalse(hide.exists)
    }

    func testNoFavoritesShowsNeitherTheSectionNorTheTip() {
        let application = UITestApp()
        defer { application.terminate() }
        application.launch().assertFixtureVisible()

        let app = application.app
        XCTAssertFalse(app.staticTexts["Favorites"].exists)
        XCTAssertFalse(app.staticTexts["Your favorite tasks appear here"].exists)
    }

    func testDismissalKeepsFavoritesVisible() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch(scenario: .todayFavorites)
        let app = application.app
        let dismiss = app.buttons["Dismiss tip"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 10))
        dismiss.tap()
        XCTAssertTrue(dismiss.waitForNonExistence(timeout: 5))
        today.assertTaskVisible("UI Test: Undated favorite")
    }

    func testTipDoesNotReappearOnOfflineRelaunch() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        application.launch(scenario: .todayFavorites).assertFixtureVisible()

        let tip = application.app.staticTexts["Your favorite tasks appear here"]
        XCTAssertTrue(tip.waitForExistence(timeout: 5))

        application.relaunch(offline: true).assertTaskVisible("UI Test: Undated favorite")
        XCTAssertFalse(tip.exists)
    }
}

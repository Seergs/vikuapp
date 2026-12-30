import UIKit
import XCTest

@MainActor
final class UITestApp {
    enum Scenario: String {
        case smoke
        case unauthenticated
        case cached
        case empty
        case todayFavorites
        case multiAccount
        case capabilityLimited
        case descriptionEditor
        case longDescriptionEditor
        case delayedDescriptionImage
        case oidcOnly
        case oauthServer
        case expiredConnection
    }

    struct Presentation {
        var referenceDate: Date?
        var timeZone: TimeZone?
        var language = "en"
        var locale = Locale(identifier: "en_US")
        var textSize: UIContentSizeCategory?
    }

    private enum LaunchMode: String {
        case fresh
        case preferencesOnly
        case resume
    }

    let app = XCUIApplication()
    private let runID: UUID
    private let presentation: Presentation
    let control: UITestControl?

    init(controlled: Bool = false, presentation: Presentation = Presentation()) {
        let id = UUID()
        self.runID = id
        self.presentation = presentation
        self.control = controlled ? UITestControl(runID: id) : nil
    }

    private var scenario: Scenario?
    private var arguments: [String] = []

    @discardableResult
    func launch(
        scenario: Scenario = .smoke,
        preservingPreferences: Bool = false,
        slowReachability: Bool = false,
        additionalArguments: [String] = [],
    ) -> TodayPage {
        self.scenario = scenario
        arguments = additionalArguments
        let mode: LaunchMode = preservingPreferences ? .preferencesOnly : .fresh
        let today = start(scenario, mode: mode, offline: false, slowReachability: slowReachability)
        if scenario == .cached {
            // Warm the SQLite cache through the normal sync path.
            today.assertFixtureVisible()
            return relaunch(offline: true)
        }
        return today
    }

    /// Starts without accounts and with the production networking stack, so
    /// onboarding connects to the disposable server in `RealServerAPI`. Local
    /// data and credentials stay in the isolated run directory.
    @discardableResult
    func launchRealServer() -> OnboardingPage {
        scenario = .unauthenticated
        arguments = ["-UITestingRealServer"]
        start(.unauthenticated, mode: .fresh, offline: false, slowReachability: false)
        return OnboardingPage(app: app)
    }

    @discardableResult
    func relaunch(offline: Bool = false) -> TodayPage {
        guard let scenario else { preconditionFailure("Launch a UI test scenario before relaunching it") }
        return start(scenario, mode: .resume, offline: offline, slowReachability: false)
    }

    func terminate() {
        app.terminate()
    }

    private func start(
        _ scenario: Scenario, mode: LaunchMode, offline: Bool, slowReachability: Bool,
    ) -> TodayPage {
        terminate()
        app.launchEnvironment["VIKU_UI_TEST_RUN_ID"] = runID.uuidString
        app.launchEnvironment["VIKU_UI_TEST_SCENARIO"] = scenario.rawValue
        app.launchEnvironment["VIKU_UI_TEST_MODE"] = mode.rawValue
        app.launchEnvironment["VIKU_UI_TEST_CONTROL_PORT"] = control.map { String($0.port) }
        app.launchEnvironment["VIKU_UI_TEST_REFERENCE_DATE"] = presentation.referenceDate.map {
            String($0.timeIntervalSince1970)
        }
        app.launchEnvironment["VIKU_UI_TEST_TIME_ZONE"] = presentation.timeZone?.identifier
        app.launchEnvironment["VIKU_UI_TEST_TEXT_SIZE"] = presentation.textSize?.rawValue
        app.launchArguments = [
            "-UITesting", "-AppleLanguages", "(\(presentation.language))", "-AppleLocale", presentation.locale.identifier,
        ] + arguments
        if offline {
            app.launchArguments.append("-UITestOffline")
        }
        if slowReachability {
            app.launchArguments.append("-UITestSlowReachability")
        }
        app.launch()
        return TodayPage(app: app)
    }
}

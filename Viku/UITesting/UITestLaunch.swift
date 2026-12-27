import Foundation
import VikunjaNetworking
import VikuWidgetKit

extension AppContainer {
    /// The launch switch and its fixtures are absent from release builds.
    static func forLaunch() -> AppContainer {
        #if DEBUG
        let process = ProcessInfo.processInfo
        if process.arguments.contains("-UITesting") {
            do {
                let launch = try UITestLaunchConfiguration(environment: process.environment)
                try launch.prepareDirectory()
                uiTestTipsDirectory = launch.directory.appendingPathComponent("Tips", isDirectory: true)
                if process.arguments.contains("-UITestingRealServer") {
                    return try makeRealServerUITestContainer(process: process, launch: launch)
                }
                return try makeUITestContainer(process: process, launch: launch)
            } catch {
                fatalError("Cannot prepare isolated UI testing state: \(error)")
            }
        }
        #endif
        return AppContainer()
    }

    #if DEBUG
    private(set) static var uiTestTipsDirectory: URL?
    private static var uiTestControlListener: UITestControlListener?

    /// Talks to a disposable Vikunja server through the production networking
    /// stack. Local data, preferences and credentials still live in the
    /// isolated run directory: never the user's Keychain, App Group or
    /// defaults. Credentials use the file-backed store because CI builds the
    /// app unsigned, where Keychain access groups are unavailable.
    private static func makeRealServerUITestContainer(
        process: ProcessInfo, launch: UITestLaunchConfiguration,
    ) throws -> AppContainer {
        let defaults = launch.makeDefaults()
        let conditions = UITestServerConditions(
            isReachable: !process.arguments.contains("-UITestOffline"),
            delaysInitialUpdate: false,
        )
        try startControlListener(process: process, launch: launch, conditions: conditions, factory: nil)
        return try AppContainer(
            accountStore: UITestAccountStore(
                directory: launch.directory, seed: launch.seed, allowsAddingAccounts: true,
            ),
            clientFactory: VikunjaInstanceClientFactory(),
            localStoreDirectory: launch.localStoreDirectory,
            defaults: defaults,
            reachabilityMonitor: conditions,
            isUITesting: true,
            appIconBadgePreference: AppIconBadgePreference(suiteName: launch.suite),
        )
    }

    private static func makeUITestContainer(
        process: ProcessInfo, launch: UITestLaunchConfiguration,
    ) throws -> AppContainer {
        let defaults = launch.makeDefaults()
        let conditions = UITestServerConditions(
            isReachable: !process.arguments.contains("-UITestOffline"),
            delaysInitialUpdate: process.arguments.contains("-UITestSlowReachability"),
        )
        let factory = try UITestClientFactory(
            directory: launch.directory, scenario: launch.scenario, resetsState: launch.mode != .resume,
            conditions: conditions,
        )
        try startControlListener(process: process, launch: launch, conditions: conditions, factory: factory)
        return try AppContainer(
            accountStore: UITestAccountStore(
                directory: launch.directory,
                seed: launch.seed,
                allowsAddingAccounts: process.arguments.contains("-UITestAllowAddingAccounts"),
            ),
            clientFactory: factory,
            localStoreDirectory: launch.localStoreDirectory,
            defaults: defaults,
            reachabilityMonitor: conditions,
            isUITesting: true,
            appIconBadgePreference: AppIconBadgePreference(suiteName: launch.suite),
        )
    }

    private static func startControlListener(
        process: ProcessInfo,
        launch: UITestLaunchConfiguration,
        conditions: UITestServerConditions,
        factory: UITestClientFactory?,
    ) throws {
        guard let port = process.environment["VIKU_UI_TEST_CONTROL_PORT"] else { return }
        let listener = try UITestControlListener(
            port: port, runID: launch.id, conditions: conditions, factory: factory,
        )
        uiTestControlListener = listener
        listener.start()
    }
    #endif
}

#if DEBUG
private struct UITestLaunchConfiguration {
    private enum ConfigurationError: Error {
        case invalidEnvironment
        case scenarioMismatch
        case missingLocalDatabase
    }

    enum Mode: String {
        case fresh
        case preferencesOnly
        case resume
    }

    let id: UUID
    let directory: URL
    let suite: String
    let mode: Mode
    let scenario: UITestScenario

    var localStoreDirectory: URL {
        directory.appendingPathComponent("LocalStore", isDirectory: true)
    }

    var seed: UITestScenario? {
        mode == .resume ? nil : scenario
    }

    init(environment: [String: String]) throws {
        guard let mode = Mode(rawValue: environment["VIKU_UI_TEST_MODE"] ?? "fresh"),
              let scenario = UITestScenario(rawValue: environment["VIKU_UI_TEST_SCENARIO"] ?? "smoke"),
              let id = UUID(uuidString: environment["VIKU_UI_TEST_RUN_ID"] ?? UUID().uuidString)
        else { throw ConfigurationError.invalidEnvironment }

        self.id = id
        self.mode = mode
        self.scenario = scenario
        self.suite = "dev.sergiosuarez.viku.uitesting.\(id.uuidString)"
        self.directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VikuUITesting", isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func makeDefaults() -> UserDefaults {
        guard let defaults = UserDefaults(suiteName: suite) else {
            fatalError("Cannot open UI testing preferences")
        }
        if mode == .fresh {
            defaults.removePersistentDomain(forName: suite)
        }
        return defaults
    }

    func prepareDirectory() throws {
        let manager = FileManager.default
        let manifest = UITestStateFile<UITestScenario>(url: directory.appendingPathComponent("scenario.json"))
        if mode == .resume {
            guard try manifest.load(seed: nil) == scenario else {
                throw ConfigurationError.scenarioMismatch
            }
            guard manager.fileExists(atPath: localStoreDirectory.appendingPathComponent("viku.sqlite").path) else {
                throw ConfigurationError.missingLocalDatabase
            }
            return
        }
        if manager.fileExists(atPath: directory.path) {
            try manager.removeItem(at: directory)
        }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = try manifest.load(seed: scenario)
    }
}

#endif

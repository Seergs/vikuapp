//
//  VikuApp.swift
//  Viku
//
//  Created by Sergio Suárez álvarez on 24/08/26.
//

import OSLog
import SwiftUI
import TipKit
import VikunjaPersistence

@main
struct VikuApp: App {
    private let container = AppContainer.launchContainer

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    /// Set the first time the scene ever reaches `.active`, so the
    /// foreground sync trigger below can skip exactly that one activation
    /// (the cold launch) without needing to guess at the OS's exact phase
    /// sequence — a real return from the background goes `.background ->
    /// .inactive -> .active`, so `oldPhase` at that point is `.inactive`,
    /// not `.background`, indistinguishable from a cold launch's own first
    /// `.inactive -> .active` step by `oldPhase` alone.
    @State private var hasCompletedInitialActivation = false
    @State private var needsSyncAfterResume = false

    init() {
        AppDelegate.container = container
        do {
            var datastore = Tips.ConfigurationOption.DatastoreLocation.applicationDefault
            #if DEBUG
            if let directory = AppContainer.uiTestTipsDirectory {
                datastore = .url(directory)
            }
            #endif
            try Tips.configure([.displayFrequency(.immediate), .datastoreLocation(datastore)])
        } catch {
            Logger(subsystem: Bundle.main.bundleIdentifier ?? "Viku", category: "TipKit")
                .error("Could not configure tips: \(error.localizedDescription)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView(container: container)
                #if DEBUG
                .modifier(UITestPresentationModifier())
                #endif
        }
        .onChange(of: scenePhase) { _, phase in
            // Refresh the widget timelines and icon badge whenever the app
            // leaves the foreground — the user may have just added or
            // completed a task. Widgets fall back to the same App Group
            // database the app synced, so they still render where they can't
            // read the keychain themselves.
            if phase == .background {
                container.refreshWidgetSnapshotsBeforeSuspension()
                AppDelegate.scheduleNextBackgroundSync()
            }
            if phase != .background {
                needsSyncAfterResume = needsSyncAfterResume || container.executionLifecycle.isSuspended
                container.executionController.enterForeground()
            }
            if phase == .active {
                // A genuine return from the background — matches the user's
                // own mental model ("I just came back, check now"). Skipped
                // on the very first activation (cold launch), which
                // `AppContainer.bootstrap()`'s `syncCoordinator.start()`
                // already covers on its own.
                if hasCompletedInitialActivation || needsSyncAfterResume {
                    Task {
                        await container.localStore.refreshExternalChanges()
                        await container.syncCoordinator.syncAllAccounts()
                    }
                }
                hasCompletedInitialActivation = true
                needsSyncAfterResume = false
            }
        }
    }
}

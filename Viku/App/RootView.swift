import Onboarding
import SwiftUI
import VikuDesignSystem
import VikuNavigation
import VikunjaCore
import WhatsNew

/// Top-level navigation between Features. Features never reference each other
/// directly, so switching from Onboarding to the main tab bar happens only
/// here, in the composition root. Also where the app's single toast host is
/// attached, so a toast floats above every screen — onboarding, tabs, and
/// sheets alike — regardless of which one triggered it.
struct RootView: View {
    let container: AppContainer

    // Credentials are intentionally absent from InstanceAccount equality.
    // A successful edit must restart screen lifecycles even if metadata matches.
    @State private var connectionRevision: UUID?
    @State private var connectedAccount: InstanceAccount?
    @State private var hasCheckedForSavedAccount = false
    /// Drives the dev-only "Preview Onboarding" row in Settings.
    @State private var isPreviewingOnboarding = false
    /// Keeps onboarding on top while the app mounts and takes over underneath.
    @State private var isLeavingOnboarding = false
    /// Slides onboarding over the app after its last connection was removed.
    /// The app stays mounted underneath until it's fully covered.
    @State private var isReturningToOnboarding = false
    /// Fades the onboarding layer out once its ready card fills the screen.
    @State private var isAppRevealed = false
    @State private var arrival = AppArrival()
    /// The release to show in the "What's New" sheet, if any — resolved
    /// once per launch (see `presentWhatsNewIfEligible`), not recomputed
    /// while the sheet is up.
    @State private var whatsNewContent: WhatsNewContent?
    @State private var isShowingWhatsNew = false
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let connectedAccount {
                // Identity is fixed within an account. Rename without resetting navigation;
                // account switches and accepted credential revisions rebuild the shell.
                MainTabView(
                    account: connectedAccount,
                    container: container,
                    onAccountsChanged: { Task { await refreshActiveAccount() } },
                    onPreviewOnboarding: { withAnimation(previewSlide) { isPreviewingOnboarding = true } },
                    activateWidgetAccount: activateWidgetAccount,
                )
                .id(connectedAccount.id)
                .id(connectionRevision)
                .environment(arrival)
                .accessibilityHidden(showsOnboarding)
            } else if !hasCheckedForSavedAccount {
                ProgressView()
            }

            // One branch for the first run and the preview, on top of the app,
            // so the flow survives the app mounting underneath it.
            if showsOnboarding {
                onboarding
                    .opacity(isAppRevealed ? 0 : 1)
                    .allowsHitTesting(!isLeavingOnboarding)
                    .transition(previewTransition)
                    .zIndex(1)
            }
        }
        .task {
            // Move any pre-existing Keychain items into the shared access
            // group before the first read, so a returning user keeps their
            // account (and the widget can see it).
            await container.bootstrap()
            // The Keychain lookup is async, so without this the app would
            // always render onboarding first — even with a saved account —
            // until this resolves.
            await refreshActiveAccount()
            hasCheckedForSavedAccount = true
            // Refresh widget timelines on launch, so the Today and Calendar
            // widgets reflect the latest sync before the app is next
            // backgrounded.
            if connectedAccount != nil {
                Task { await container.refreshWidgetSnapshots() }
                // Every saved account with notifications enabled, not just
                // the active one — notifications are meant to surface
                // things while the user isn't looking at that account.
                Task { await container.syncNotificationWebhooksForAllAccounts() }
                // A returning launch: this account already existed before
                // today, so it's eligible to see new content.
                presentWhatsNewIfEligible(hasCompletedOnboarding: true)
            }
        }
        .onOpenURL { url in
            // Parked on the router until the screen that acts on it is
            // mounted — on a cold launch this fires before the tab shell
            // exists. See `DeepLinkRouter`.
            guard let link = DeepLink(url: url) else { return }
            container.deepLinkRouter.open(link)
        }
        .toastHost(container.toastCenter)
        // Applied at the root so every screen — onboarding, tabs, sheets —
        // follows the user's theme preference. `nil` (the `.system` case)
        // leaves the view hierarchy following the device setting.
        .preferredColorScheme(container.themeCenter.colorScheme)
        .environment(\.vikuPalette, container.themeCenter.palette)
        // Present What's New above the tab bar regardless of the selected tab.
        .sheet(
            isPresented: $isShowingWhatsNew,
            onDismiss: {
                // Fires for every dismissal path alike (swipe, the sheet's
                // own "dismiss" action, or a deep link that closed it
                // first) — see `WhatsNewActionDispatcher`.
                if let whatsNewContent {
                    container.whatsNewSeenVersionStore.setLastSeenReleaseVersion(whatsNewContent.release.version)
                }
            },
            content: {
                if let whatsNewContent {
                    WhatsNewSheetView {
                        WhatsNewSheetViewModel(content: whatsNewContent) { action in
                            WhatsNewActionDispatcher(
                                dismissSheet: { isShowingWhatsNew = false },
                                resolveDeepLink: { DeepLink(url: $0) },
                                openDeepLink: { container.deepLinkRouter.open($0) },
                                openURL: { openURL($0) },
                            ).dispatch(action)
                        }
                    }
                }
            },
        )
    }

    private var showsOnboarding: Bool {
        guard hasCheckedForSavedAccount else { return false }
        return connectedAccount == nil || isPreviewingOnboarding || isLeavingOnboarding
            || isReturningToOnboarding
    }

    private var previewSlide: Animation {
        reduceMotion ? .easeOut(duration: 0.3) : .spring(response: 0.45, dampingFraction: 1)
    }

    private var previewTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom)
    }

    private var onboarding: some View {
        OnboardingFlowView(
            clientFactory: container.clientFactory,
            snapshotProvider: container.syncCoordinator,
            accountStore: container.accountStore,
            makeSignInViewModel: container.makeInstanceSetupViewModel,
            prepareApp: prepareApp,
            onLeave: { Task { await revealApp() } },
            onClose: isPreviewingOnboarding ? { closeOnboardingPreview() } : nil,
        )
    }

    private func closeOnboardingPreview() {
        withAnimation(previewSlide) {
            isPreviewingOnboarding = false
        } completion: {
            // The preview may have saved a connection before it was closed.
            Task { await refreshActiveAccount() }
        }
    }

    /// Mounts the app for the connection onboarding just saved, still hidden
    /// behind it, with its content and bars held back.
    private func prepareApp() async -> Bool {
        isLeavingOnboarding = true
        arrival.phase = reduceMotion ? .complete : .waiting
        await refreshActiveAccount()
        guard connectedAccount != nil else {
            isLeavingOnboarding = false
            arrival.phase = .complete
            return false
        }
        // Lets the first layout of every tab finish before anything moves.
        try? await Task.sleep(for: .milliseconds(50))
        return true
    }

    /// Runs alongside the ready card growing. All times count from the tap.
    private func revealApp() async {
        let isFirstRun = !isPreviewingOnboarding
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.3)) { isAppRevealed = true }
            try? await Task.sleep(for: .milliseconds(300))
        } else {
            let clock = ContinuousClock()
            let start = clock.now
            try? await clock.sleep(until: start + .milliseconds(300))
            withAnimation(.easeOut(duration: 0.25)) { isAppRevealed = true }
            try? await clock.sleep(until: start + .milliseconds(680))
            arrival.phase = .content
            try? await clock.sleep(until: start + .seconds(1))
            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { arrival.phase = .complete }
        }
        isPreviewingOnboarding = false
        isLeavingOnboarding = false
        isAppRevealed = false
        AccessibilityNotification.ScreenChanged().post()
        if isFirstRun {
            // A fresh install, not a returning launch, see
            // `presentWhatsNewIfEligible`'s doc comment.
            presentWhatsNewIfEligible(hasCompletedOnboarding: false)
        }
    }

    /// Resolves and, if eligible, shows the "What's New" sheet for the
    /// current bundled release. `hasCompletedOnboarding` must be `false`
    /// only at the exact call site where `connectedAccount` was just
    /// created by onboarding this instant, not a returning launch — see
    /// `WhatsNewPresentationResolver`'s doc comment.
    private func presentWhatsNewIfEligible(hasCompletedOnboarding: Bool) {
        guard let content = container.whatsNewContentToPresent(hasCompletedOnboarding: hasCompletedOnboarding) else {
            return
        }
        whatsNewContent = content
        isShowingWhatsNew = true
    }

    private func activateWidgetAccount(_ id: UUID) async throws {
        try await container.accountStore.setActiveAccount(id: id)
        await refreshActiveAccount()
        guard connectedAccount?.id == id else { throw VikunjaError.notFound }
    }

    private func returnToOnboarding() {
        guard !isReturningToOnboarding else { return }
        withAnimation(previewSlide, completionCriteria: .removed) {
            isReturningToOnboarding = true
        } completion: {
            connectedAccount = nil
            connectionRevision = nil
            isReturningToOnboarding = false
            AccessibilityNotification.ScreenChanged().post()
        }
        // Widgets and the icon badge would keep the removed account's tasks.
        Task { await container.refreshWidgetSnapshots() }
    }

    /// Re-reads the active account from the store and updates
    /// `connectedAccount` accordingly — `nil` goes back to onboarding (the last
    /// connection was just deleted). `Settings`' view models fire
    /// their "active account changed" callback synchronously, so
    /// `MainTabView.onAccountsChanged` wraps this in its own `Task`.
    private func refreshActiveAccount() async {
        let previousID = connectedAccount?.id
        let previousRevision = connectionRevision
        let activeAccount = try? await container.accountStore.activeAccount()
        guard activeAccount != nil || connectedAccount == nil else {
            returnToOnboarding()
            return
        }
        connectedAccount = activeAccount
        connectionRevision = connectedAccount.flatMap { container.credentialRevisions[$0.id] }
        // Refresh the cached default project once per launch and on every
        // account switch — quick-add reads the cache, never the network.
        if let connectedAccount,
           previousID != connectedAccount.id || previousRevision != connectionRevision {
            Task { await container.refreshDefaultProject(account: connectedAccount) }
        }
    }
}

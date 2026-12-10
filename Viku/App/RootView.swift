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
    /// Drives the dev-only "Preview Onboarding" row in Settings — see
    /// `OnboardingPreviewView`. Session-only `@State`, not persisted.
    @State private var isPreviewingOnboarding = false
    /// The release to show in the "What's New" sheet, if any — resolved
    /// once per launch (see `presentWhatsNewIfEligible`), not recomputed
    /// while the sheet is up.
    @State private var whatsNewContent: WhatsNewContent?
    @State private var isShowingWhatsNew = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if let connectedAccount {
                // Identity is fixed within an account. Rename without resetting navigation;
                // account switches and accepted credential revisions rebuild the shell.
                MainTabView(
                    account: connectedAccount,
                    container: container,
                    onAccountsChanged: { Task { await refreshActiveAccount() } },
                    onPreviewOnboarding: { isPreviewingOnboarding = true },
                    activateWidgetAccount: activateWidgetAccount,
                )
                .id(connectedAccount.id)
                .id(connectionRevision)
            } else if hasCheckedForSavedAccount {
                NavigationStack {
                    InstanceSetupView(
                        makeViewModel: container.makeInstanceSetupViewModel,
                        onConnectionSaved: { account in
                            connectedAccount = account
                            Task { await container.refreshDefaultProject(account: account) }
                            // A fresh install, not a returning launch — see
                            // `presentWhatsNewIfEligible`'s doc comment.
                            presentWhatsNewIfEligible(hasCompletedOnboarding: false)
                        },
                    )
                }
            } else {
                ProgressView()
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
        // Dev-only: lets a saved-in user look at the first-launch screen
        // again without deleting their real connection. Saving a connection
        // here still goes through the normal flow and switches the active
        // account, exactly like real onboarding would.
        .fullScreenCover(isPresented: $isPreviewingOnboarding) {
            OnboardingPreviewView(
                container: container,
                onConnectionSaved: { account in
                    connectedAccount = account
                    isPreviewingOnboarding = false
                    Task { await container.refreshDefaultProject(account: account) }
                },
                onClose: { isPreviewingOnboarding = false },
            )
        }
        // Presented at the root, same as the dev-only onboarding preview
        // above, so it layers over the tab bar regardless of which tab is
        // active. Never collides with onboarding itself or that preview:
        // both only ever run while `connectedAccount` is nil or has just
        // been set this instant, and `presentWhatsNewIfEligible` only ever
        // shows content for a *returning* account.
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

    /// Re-reads the active account from the store and updates
    /// `connectedAccount` accordingly — `nil` drops back to onboarding (e.g.
    /// the last connection was just deleted). `Settings`' view models fire
    /// their "active account changed" callback synchronously, so
    /// `MainTabView.onAccountsChanged` wraps this in its own `Task`.
    private func refreshActiveAccount() async {
        let previousID = connectedAccount?.id
        let previousRevision = connectionRevision
        connectedAccount = try? await container.accountStore.activeAccount()
        connectionRevision = connectedAccount.flatMap { container.credentialRevisions[$0.id] }
        // Refresh the cached default project once per launch and on every
        // account switch — quick-add reads the cache, never the network.
        if let connectedAccount,
           previousID != connectedAccount.id || previousRevision != connectionRevision {
            Task { await container.refreshDefaultProject(account: connectedAccount) }
        }
    }
}

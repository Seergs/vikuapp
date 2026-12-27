import SwiftUI
import VikuDesignSystem
import VikuNavigation
import VikunjaCore

/// The first-run flow: find the server, sign in, and confirm the connection.
///
/// The account is saved when sign-in succeeds, before the confirmation screen.
/// Leaving that screen hands over to the app: `prepareApp` puts it in place
/// underneath, then `onLeave` runs as the ready card starts filling the screen.
public struct OnboardingFlowView: View {
    @State private var router = Router<OnboardingRoute>()
    @State private var serverAddress = ""
    @State private var usesHTTP = false
    @State private var discovery: OnboardingServerDiscovery
    @State private var signIn: SignIn?
    @State private var confirmation: OnboardingConfirmationViewModel?
    private let snapshotProvider: InitialSnapshotSummaryProviding
    private let accountStore: AccountStoreProtocol
    private let makeSignInViewModel: () -> InstanceSetupViewModel
    private let prepareApp: () async -> Bool
    private let onLeave: () -> Void
    private let onClose: (() -> Void)?

    private struct SignIn {
        let host: String
        let info: VikunjaServerInfo
        let viewModel: InstanceSetupViewModel
    }

    /// - Parameters:
    ///   - prepareApp: Returns `false` when the app can't open yet, which keeps
    ///     the person on the confirmation screen.
    ///   - onLeave: The flow is on its way out and takes no more input.
    ///   - onClose: Adds a Close button to every screen. `nil` when there is
    ///     nothing behind the flow to go back to.
    public init(
        clientFactory: InstanceClientFactoryProtocol,
        snapshotProvider: InitialSnapshotSummaryProviding,
        accountStore: AccountStoreProtocol,
        makeSignInViewModel: @escaping () -> InstanceSetupViewModel,
        prepareApp: @escaping () async -> Bool,
        onLeave: @escaping () -> Void,
        onClose: (() -> Void)? = nil,
    ) {
        _discovery = State(initialValue: OnboardingServerDiscovery(clientFactory: clientFactory))
        self.snapshotProvider = snapshotProvider
        self.accountStore = accountStore
        self.makeSignInViewModel = makeSignInViewModel
        self.prepareApp = prepareApp
        self.onLeave = onLeave
        self.onClose = onClose
    }

    public var body: some View {
        @Bindable var router = router

        NavigationStack(path: $router.path) {
            welcomeScreen
                .navigationDestination(for: OnboardingRoute.self) { route in
                    switch route {
                    case .serverURL:
                        serverURLScreen
                    case .signIn:
                        signInScreen
                    case .verification:
                        verificationScreen
                    case .confirmation:
                        confirmationScreen
                    }
                }
        }
    }

    private var welcomeScreen: some View {
        OnboardingWelcomeView {
            router.push(.serverURL)
        }
        .toolbar { closeToolbarItem }
    }

    private var serverURLScreen: some View {
        OnboardingServerURLView(
            serverAddress: $serverAddress, usesHTTP: $usesHTTP, discovery: discovery,
        ) { url, server in
            let viewModel = makeSignInViewModel()
            viewModel.use(server, at: url)
            signIn = SignIn(host: url.host() ?? url.absoluteString, info: server.info, viewModel: viewModel)
            router.push(.signIn)
        }
        .toolbar { closeToolbarItem }
    }

    @ViewBuilder
    private var signInScreen: some View {
        if let signIn {
            OnboardingSignInView(
                host: signIn.host,
                serverInfo: signIn.info,
                viewModel: signIn.viewModel,
                onSignedIn: { showConfirmation(for: signIn) },
                onVerificationNeeded: { router.push(.verification) },
            )
            .onChange(of: signIn.viewModel.savedAccount) { _, _ in
                prepareConfirmation(for: signIn)
            }
            .toolbar { closeToolbarItem }
        }
    }

    @ViewBuilder
    private var verificationScreen: some View {
        if let signIn {
            OnboardingVerificationView(host: signIn.host, viewModel: signIn.viewModel) {
                showConfirmation(for: signIn)
            }
            .onChange(of: signIn.viewModel.savedAccount) { _, _ in
                prepareConfirmation(for: signIn)
            }
            .toolbar { closeToolbarItem }
        }
    }

    private func showConfirmation(for signIn: SignIn) {
        prepareConfirmation(for: signIn)
        router.push(.confirmation)
    }

    @ViewBuilder
    private var confirmationScreen: some View {
        if let confirmation {
            OnboardingConfirmationView(
                viewModel: confirmation, prepareApp: prepareApp, onLeave: onLeave,
            )
            .onDisappear { signIn?.viewModel.clearConfirmedInputs() }
            .navigationBarBackButtonHidden()
            .toolbar { closeToolbarItem }
        }
    }

    private func prepareConfirmation(for signIn: SignIn) {
        guard confirmation == nil,
              let account = signIn.viewModel.savedAccount,
              let user = signIn.viewModel.savedUser else { return }

        let model = OnboardingConfirmationViewModel(
            accountID: account.id, host: signIn.host, user: user,
            provider: snapshotProvider, accountStore: accountStore,
        )
        confirmation = model
        model.start()
    }

    @ToolbarContentBuilder
    private var closeToolbarItem: some ToolbarContent {
        if let onClose {
            ToolbarItem(placement: .primaryAction) {
                Button(action: onClose) {
                    Text("Close", bundle: .module)
                }
            }
        }
    }
}

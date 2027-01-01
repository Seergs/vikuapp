import SwiftUI
import VikuDesignSystem
import VikuNavigation
import VikunjaCore

/// Finds a server, signs in, and confirms the connection.
///
/// The account is saved when sign-in succeeds, before the confirmation screen.
/// Leaving that screen hands over to the app: `prepareApp` puts it in place
/// underneath, then `onLeave` runs as the ready card starts filling the screen.
public struct OnboardingFlowView: View {
    @State private var router = Router<OnboardingRoute>()
    @State private var returnPath: NavigationPath?
    @State private var serverAddress = ""
    @State private var usesHTTP = false
    @State private var discovery: OnboardingServerDiscovery
    @State private var signIn: SignIn?
    @State private var confirmation: OnboardingConfirmationViewModel?
    private let snapshotProvider: InitialSnapshotSummaryProviding
    private let accountStore: AccountStoreProtocol
    private let makeSignInViewModel: () -> InstanceSetupViewModel
    private let appRouter: AppRouter?
    private let prepareApp: () async -> Bool
    private let onLeave: () -> Void
    private let onClose: (() -> Void)?

    private struct SignIn {
        let host: String
        let info: VikunjaServerInfo
        let viewModel: InstanceSetupViewModel
    }

    /// - Parameters:
    ///   - appRouter: The host stack for a pushed flow that starts at the server address.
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
        appRouter: AppRouter? = nil,
        prepareApp: @escaping () async -> Bool = { true },
        onLeave: @escaping () -> Void,
        onClose: (() -> Void)? = nil,
    ) {
        _discovery = State(initialValue: OnboardingServerDiscovery(clientFactory: clientFactory))
        self.snapshotProvider = snapshotProvider
        self.accountStore = accountStore
        self.makeSignInViewModel = makeSignInViewModel
        self.appRouter = appRouter
        _returnPath = State(initialValue: appRouter.map {
            var path = $0.path
            if !path.isEmpty {
                path.removeLast()
            }
            return path
        })
        self.prepareApp = prepareApp
        self.onLeave = onLeave
        self.onClose = onClose
    }

    public var body: some View {
        @Bindable var router = router

        if appRouter != nil {
            destinations(startingAt: serverURLScreen)
                #if os(iOS)
                .toolbar(.hidden, for: .tabBar)
                #endif
        } else {
            NavigationStack(path: $router.path) {
                destinations(startingAt: welcomeScreen)
            }
        }
    }

    private func destinations(startingAt screen: some View) -> some View {
        screen.navigationDestination(for: OnboardingRoute.self) { route in
            destination(for: route)
                #if os(iOS)
                .toolbar(appRouter == nil ? .automatic : .hidden, for: .tabBar)
                #endif
        }
    }

    @ViewBuilder
    private func destination(for route: OnboardingRoute) -> some View {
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

    private var welcomeScreen: some View {
        OnboardingWelcomeView {
            push(.serverURL)
        }
        .toolbar { closeToolbarItem }
    }

    private func push(_ route: OnboardingRoute) {
        if let appRouter {
            appRouter.push(route)
        } else {
            router.push(route)
        }
    }

    private var serverURLScreen: some View {
        OnboardingServerURLView(
            serverAddress: $serverAddress, usesHTTP: $usesHTTP, discovery: discovery,
        ) { url, server in
            let viewModel = makeSignInViewModel()
            viewModel.use(server, at: url)
            signIn = SignIn(host: url.host() ?? url.absoluteString, info: server.info, viewModel: viewModel)
            push(.signIn)
        }
        .toolbar { closeToolbarItem }
    }

    @ViewBuilder
    private var signInScreen: some View {
        if let signIn {
            OnboardingSignInView(
                host: signIn.host,
                serverInfo: signIn.info,
                isAddingConnection: appRouter != nil,
                viewModel: signIn.viewModel,
                onSignedIn: { showConfirmation(for: signIn) },
                onVerificationNeeded: { push(.verification) },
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
        push(.confirmation)
    }

    @ViewBuilder
    private var confirmationScreen: some View {
        if let confirmation {
            OnboardingConfirmationView(
                viewModel: confirmation,
                animatesArrival: appRouter == nil,
                prepareApp: prepareApp,
                onLeave: onLeave,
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

    private func closePushedFlow() {
        guard let appRouter, let returnPath else { return }
        if signIn?.viewModel.savedAccount != nil {
            onLeave()
        } else {
            withAnimation {
                appRouter.path = returnPath
            } completion: {
                // Reconcile sign-in if it finished while the stack was popping.
                onLeave()
            }
        }
    }

    @ToolbarContentBuilder
    private var closeToolbarItem: some ToolbarContent {
        if let close = appRouter == nil ? onClose : closePushedFlow {
            ToolbarItem(placement: .primaryAction) {
                Button(action: close) {
                    Text("Close", bundle: .module)
                }
            }
        }
    }
}

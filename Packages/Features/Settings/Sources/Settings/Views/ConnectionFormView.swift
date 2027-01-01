import Foundation
import SwiftUI
import VikuDesignSystem
import VikuNavigation
import VikunjaCore
import VikuUI
#if os(iOS)
import UIKit
#endif

/// The add/edit connection screen: name, instance URL, API token, a "Test
/// Connection" probe, and — only in edit mode — a "Delete Connection" action.
/// Pushed onto the Settings tab's own stack (from `ConnectionsListView`)
/// rather than presented as a sheet, since it's a step within that stack
/// rather than an independent flow.
public struct ConnectionFormView: View {
    @State private var viewModel: ConnectionFormViewModel
    let router: AppRouter
    let onNameSaved: () -> Void
    @State private var isTokenVisible = false
    @State private var isPasswordVisible = false
    @State private var isConfirmingDelete = false
    @State private var reauthenticationSheet: ReauthenticationSheet?
    #if os(iOS)
    @State private var credentialSheetDetent: PresentationDetent = .medium
    #endif
    @State private var isPreparingReauthentication = false
    @State private var reauthenticationStartedFromBanner = false
    @State private var isChoosingAnotherSignInMethod = false

    private enum ReauthenticationSheet: String, Identifiable {
        case password
        case apiToken
        case providers
        var id: String {
            rawValue
        }
    }

    @State private var reauthenticationProviders: [OIDCProvider] = []
    @FocusState private var isNameFocused: Bool
    @FocusState private var isTOTPFocused: Bool
    @State private var loading = LoadingPresentation()
    @State private var authenticationTask: Task<Void, Never>?
    @State private var activeOIDCProviderKey: String?
    @State private var isSigningInWithInstance = false
    /// Reveals the API token field under the instance sign-in, the one
    /// alternative kept when the instance has its own sign-in page.
    @State private var isUsingAPIToken = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasLoaded = false
    @State private var hasSettled = false
    @Environment(\.vikuPalette) private var palette

    /// Takes a factory rather than an already-built view model — see
    /// `ConnectionsListView.init`'s doc comment for why this has to be
    /// `@State`-owned instead of a plain `@Bindable` property.
    public init(
        makeViewModel: @escaping () -> ConnectionFormViewModel,
        router: AppRouter,
        onNameSaved: @escaping () -> Void,
    ) {
        self.onNameSaved = onNameSaved
        _viewModel = State(initialValue: makeViewModel())
        self.router = router
    }

    public var body: some View {
        sessionPresentation(ScrollViewReader { proxy in
            scrollContent(proxy: proxy)
        })
        .sheet(item: $reauthenticationSheet, onDismiss: dismissReauthenticationSheet) { sheet in
            reauthenticationContent(sheet)
        }
        .onDisappear {
            authenticationTask?.cancel()
            viewModel.finishNameEditing(onSaved: onNameSaved)
        }
    }

    private func scrollContent(proxy: ScrollViewProxy) -> some View {
        ScrollView {
            formFields
                .padding(VikuSpacing.md)
        }
        .background(palette.pageBackground)
        .navigationTitle(
            viewModel.isEditing
                ? Text("Connection", bundle: .module)
                : Text("New Connection", bundle: .module),
        )
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            await viewModel.load()
            hasLoaded = true
            #if os(macOS)
            // No push-transition/keyboard race to wait out here.
            hasSettled = true
            #endif
            attemptAutoFocus()
        }
        #if os(iOS)
        // Neither a fixed delay nor SwiftUI's own `withAnimation(...)
        // completion:` reliably catches when this screen's push transition
        // has actually finished (NavigationStack push is bridged through a
        // UINavigationController, not a purely SwiftUI-animatable value) -
        // focusing while it's still sliding in briefly breaks the keyboard's
        // translucent backdrop on device. Going straight to UIKit's own
        // `transitionCoordinator`, the API meant for exactly this, instead.
        .background {
            PushTransitionSettledDetector {
                hasSettled = true
                attemptAutoFocus()
            }
            .allowsHitTesting(false)
        }
        #endif
        .task { await viewModel.loadConnectionSummary() }
        .task(id: viewModel.urlText) {
            guard !viewModel.isEditing else { return }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await viewModel.checkLocalAuthAvailability()
        }
        .onChange(of: viewModel.awaitingTOTP) { _, isAwaiting in
            guard isAwaiting, reauthenticationSheet == nil else { return }
            Task { await revealTOTPField(proxy: proxy) }
        }
        .confirmationDialog(
            Text("Remove this connection?", bundle: .module),
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible,
        ) {
            deleteConfirmationActions
        } message: {
            deleteConfirmationMessage
        }
    }

    private func sessionPresentation(_ content: some View) -> some View {
        content
            .onChange(
                of: isPreparingReauthentication || (viewModel.isSaving && viewModel.showsCredentials),
                initial: true,
            ) { _, saving in
                loading.setLoading(saving)
            }
            .task(id: loading.nextUpdate) {
                guard let next = loading.nextUpdate else { return }
                do { try await ContinuousClock().sleep(until: next) } catch { return }
                loading.advance()
            }
            .onChange(of: viewModel.completedSignIn) { _, saved in
                guard viewModel.showsCredentials else { return }
                loading.setLoading(viewModel.isSaving)
                if saved != nil, !loading.isVisible {
                    viewModel.finishSavePresentation()
                    reauthenticationSheet = nil
                    router.pop()
                }
            }
            .onChange(of: loading.isVisible) { _, visible in
                if !visible, viewModel.completedSignIn != nil {
                    viewModel.finishSavePresentation()
                    reauthenticationSheet = nil
                    router.pop()
                }
            }
    }

    private func attemptAutoFocus() {
        guard hasLoaded, hasSettled, viewModel.displayName.isEmpty else { return }
        isNameFocused = true
    }

    /// Scrolls the newly inserted two-factor field into view and focuses it,
    /// so the field doesn't just silently appear below the fold with no cue.
    private func revealTOTPField(proxy: ScrollViewProxy) async {
        // Let the field's insertion transition commit before scrolling to it,
        // otherwise `scrollTo` targets an anchor that isn't laid out yet.
        do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
            proxy.scrollTo("totpField", anchor: .center)
        }
        do { try await Task.sleep(for: reduceMotion ? .zero : .milliseconds(300)) } catch { return }
        isTOTPFocused = true
    }

    @ViewBuilder
    private var deleteConfirmationActions: some View {
        Button(role: .destructive) {
            Task {
                if await viewModel.deleteConnection() {
                    // Onboarding covers this screen after the last connection.
                    if !viewModel.isLastConnection {
                        router.pop()
                    }
                } else {
                    viewModel.flushNameSave(onSaved: onNameSaved)
                }
            }
        } label: {
            Text("Remove Connection", bundle: .module)
        }
        Button(role: .cancel) {} label: {
            Text("Cancel", bundle: .module)
        }
    }

    private var deleteConfirmationMessage: some View {
        ConnectionRemovalMessage(viewModel: viewModel)
    }

    private var formFields: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.lg) {
            if let account = viewModel.editingAccount {
                connectionHeader(account)
                if viewModel.needsReauthentication {
                    expiredSessionBanner
                }
                editNameSection
                connectionIdentity
                serverDetails(account)
                deleteConnectionButton
            } else {
                VStack(alignment: .leading, spacing: VikuSpacing.md) {
                    nameField
                    FormField(
                        label: String(localized: "Instance URL", bundle: .module),
                        placeholder: String(localized: "https://tasks.yourcompany.com", bundle: .module),
                        text: $viewModel.urlText,
                    )
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .autocorrectionDisabled()

                    if viewModel.urlUsesInsecureScheme {
                        insecureConnectionToggle
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    credentialFields
                }
                .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: viewModel.urlUsesInsecureScheme)
                credentialActions
            }
        }
        .disabled(
            isPreparingReauthentication || (viewModel.showsCredentials && viewModel.isSaving)
                || loading.isVisible || viewModel.isDeleting,
        )
        .animation(reduceMotion ? nil : .smooth, value: viewModel.showsCredentials)
    }

    private var editNameSection: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.md) {
            Text("Name", bundle: .module)
                .textCase(.uppercase)
                .font(VikuFont.headline)
                .foregroundStyle(palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("connection.name.heading")

            TextField(String(localized: "Name", bundle: .module), text: $viewModel.displayName)
                .font(VikuFont.body)
                .focused($isNameFocused)
                .padding(VikuSpacing.md)
                .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: VikuRadius.md))
                .submitLabel(.done)
                .accessibilityIdentifier("connection.name")
                .onChange(of: viewModel.displayName) { _, _ in viewModel.scheduleNameSave(onSaved: onNameSaved) }
                .onSubmit { viewModel.flushNameSave(onSaved: onNameSaved) }

            if let error = viewModel.nameSaveError {
                StatusBanner(style: .danger, message: error)
            }
        }
    }

    private var nameField: some View {
        FormField(
            label: String(localized: "Connection Name", bundle: .module),
            placeholder: String(localized: "e.g. Office Server", bundle: .module),
            text: $viewModel.displayName,
        )
        .focused($isNameFocused)
    }

    @ViewBuilder
    private var credentialFields: some View {
        if viewModel.offersOAuth {
            instanceSignInSection
                .transition(.opacity)
        } else {
            AuthMethodAccordion(
                expanded: $viewModel.credentialMode,
                isPasswordEnabled: viewModel.offersPassword,
                isOIDCEnabled: !viewModel.offeredOIDCProviders.isEmpty,
                currentMethod: viewModel.currentMethod,
                apiToken: { tokenField() },
                password: { passwordFields() },
                oidc: { oidcProvidersSection },
            )
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var credentialActions: some View {
        if showsTestConnection {
            testConnectionButton
        }
        validationBanner
        if showsSave {
            saveButton
        }
    }

    @ViewBuilder
    private var validationBanner: some View {
        if case let .failure(message) = viewModel.validationState {
            StatusBanner(style: .danger, message: message)
        } else if viewModel.validationState == .success {
            StatusBanner(
                style: .success,
                message: viewModel.savedAccount != nil
                    ? String(localized: "Saved", bundle: .module)
                    : String(localized: "Connection successful", bundle: .module),
            )
        }
    }

    private func connectionHeader(_ account: InstanceAccount) -> some View {
        VStack(spacing: VikuSpacing.md) {
            AccountAvatarView(
                userDisplayName: viewModel.accountDisplayName,
                avatar: viewModel.accountAvatar,
                style: .header,
            )
            VStack(spacing: VikuSpacing.xs) {
                Text(verbatim: viewModel.draftName ?? viewModel.savedName ?? account.displayName)
                    .font(VikuFont.title.bold())
                    .foregroundStyle(palette.textPrimary)
                connectionMetadata(host: account.displayHost)
            }
            .font(VikuFont.subheadline)
            .foregroundStyle(palette.textSecondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, VikuSpacing.sm)
    }

    private var expiredSessionBanner: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.sm) {
            VikuAuthFeedbackCard(
                title: String(localized: "Your session expired.", bundle: .module),
                detail: String(
                    localized: "Your changes are saved here and sync when you sign in again.",
                    bundle: .module,
                ),
                severity: .warning,
                accessibilityIdentifier: "connection.expiredSession.message",
            ) {
                Button {
                    startReauthentication(fromBanner: true)
                } label: {
                    HStack(spacing: VikuSpacing.sm) {
                        Text("Sign In", bundle: .module)
                        if reauthenticationStartedFromBanner, loading.isVisible, reauthenticationSheet == nil {
                            ProgressView()
                                .tint(palette.brandForeground)
                        }
                    }
                    .foregroundStyle(palette.brandForeground)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.brand)
                .accessibilityIdentifier("connection.expiredSession.signIn")
            }

            if reauthenticationStartedFromBanner, let error = viewModel.reauthenticationError {
                VikuAuthFeedbackCard(
                    title: viewModel.browserCompletionFailure?.title ?? error,
                    detail: viewModel.browserCompletionFailure?.detail,
                )
            }
        }
    }

    private func connectionMetadata(host: String) -> some View {
        VStack(spacing: VikuSpacing.xs) {
            Text(verbatim: host)
                .accessibilityIdentifier("connection.summary.address")
            connectionVersion
        }
    }

    @ViewBuilder
    private var connectionVersion: some View {
        if let version = formattedServerVersion {
            Text("Vikunja \(version)", bundle: .module)
                .accessibilityIdentifier("connection.summary.version")
        }
    }

    private var formattedServerVersion: String? {
        viewModel.serverVersion.map { $0.hasPrefix("v") ? $0 : "v\($0)" }
    }

    private func serverDetails(_ account: InstanceAccount) -> some View {
        VStack(alignment: .leading, spacing: VikuSpacing.md) {
            Text("Server", bundle: .module)
                .font(VikuFont.headline)
                .foregroundStyle(palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: VikuSpacing.sm) {
                serverDetail(
                    label: Text("Address", bundle: .module),
                    value: account.displayHost,
                    identifier: "connection.server.address",
                )
                Divider()
                serverDetail(
                    label: Text("Version", bundle: .module),
                    value: formattedServerVersion ?? String(localized: "Unavailable", bundle: .module),
                    identifier: "connection.server.version",
                )
            }
            .padding(VikuSpacing.md)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: VikuRadius.md))
        }
    }

    private func serverDetail(label: Text, value: String, identifier: String) -> some View {
        let valueText = Text(verbatim: value)
            .foregroundStyle(palette.textTertiary)
            .accessibilityIdentifier(identifier)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: VikuSpacing.md) {
                label.fixedSize()
                Spacer(minLength: 0)
                valueText.fixedSize()
            }
            VStack(alignment: .leading, spacing: VikuSpacing.xs) {
                label
                valueText
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(VikuFont.body)
    }

    /// Testing the connection is how the access-method cards learn what the
    /// server offers; the instance sign-in checks the server itself.
    private var showsTestConnection: Bool {
        viewModel.showsCredentials && !viewModel.offersOAuth && viewModel.credentialMode != .oidc
    }

    /// Without credentials on screen, saving only renames the connection.
    private var showsSave: Bool {
        guard viewModel.showsCredentials else { return true }
        return viewModel.offersOAuth ? isUsingAPIToken : viewModel.credentialMode != .oidc
    }

    /// The instance's own sign-in page, offered instead of the access-method
    /// cards when the instance has one: it handles password, single sign-on
    /// and two-factor itself. An API token stays one tap away.
    private var instanceSignInSection: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.md) {
            Button {
                isSigningInWithInstance = true
                authenticationTask = Task {
                    await viewModel.signInWithOAuth()
                    isSigningInWithInstance = false
                }
            } label: {
                Text("Sign In", bundle: .module)
                    .font(VikuFont.body)
                    .fontWeight(.bold)
                    .foregroundStyle(palette.brandForeground)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, VikuSpacing.md + VikuSpacing.xs)
                    .contentShape(Rectangle())
                    .background(
                        palette.brand,
                        in: RoundedRectangle(cornerRadius: VikuRadius.md, style: .continuous),
                    )
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.canSignInWithOAuth)
            .overlay(alignment: .trailing) {
                if loading.isVisible, isSigningInWithInstance {
                    ProgressView()
                        .tint(palette.brandForeground)
                        .padding(.trailing, VikuSpacing.md)
                }
            }
            .opacity(viewModel.canSignInWithOAuth ? 1 : 0.4)
            .accessibilityIdentifier("connection.signIn")

            Text("You'll finish signing in on your instance's own page.", bundle: .module)
                .font(VikuFont.caption)
                .foregroundStyle(palette.textSecondary)

            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.28)) { isUsingAPIToken.toggle() }
            } label: {
                Text(isUsingAPIToken
                    ? String(localized: "Hide API token", bundle: .module)
                    : String(localized: "Use an API token instead", bundle: .module))
                    .font(VikuFont.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.brand)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("connection.useAPIToken")

            if isUsingAPIToken {
                tokenField()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var connectionIdentity: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.md) {
            Text("Account", bundle: .module)
                .font(VikuFont.headline)
                .foregroundStyle(palette.textPrimary)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: VikuSpacing.sm) {
                HStack(spacing: VikuSpacing.sm) {
                    AccountAvatarView(userDisplayName: viewModel.accountDisplayName, avatar: nil, style: .neutral)
                    VStack(alignment: .leading, spacing: VikuSpacing.xs) {
                        if let name = viewModel.accountProfileName {
                            Text(verbatim: name)
                                .font(VikuFont.body)
                                .foregroundStyle(palette.textPrimary)
                        }
                        let username = viewModel.accountUsername
                        if viewModel.accountProfileName == nil, username == nil {
                            Text("Vikunja Account", bundle: .module)
                                .font(VikuFont.body)
                                .foregroundStyle(palette.textPrimary)
                        }
                        if username != nil || viewModel.currentMethod != nil {
                            Text(verbatim: accountSubtitle(username: username))
                                .font(viewModel.accountProfileName == nil ? VikuFont.body : VikuFont.footnote)
                                .foregroundStyle(
                                    viewModel.accountProfileName == nil ? palette.textPrimary : palette.textTertiary,
                                )
                        }
                        if viewModel.accountProfileName == nil, username != nil {
                            Text(verbatim: authenticationDescription)
                                .font(VikuFont.footnote)
                                .foregroundStyle(palette.textTertiary)
                        }
                    }
                }

                Divider()
                reauthenticationButton
                if !viewModel.alternativeSignInMethods.isEmpty {
                    alternativeSignInButton
                }
                if !reauthenticationStartedFromBanner, let error = viewModel.reauthenticationError {
                    if let failure = viewModel.browserCompletionFailure {
                        VikuAuthFeedbackCard(title: failure.title, detail: failure.detail)
                    } else {
                        StatusBanner(style: .danger, message: error)
                    }
                }
            }
            .padding(VikuSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: VikuRadius.md))

            Text("To switch accounts or servers, add a new connection.", bundle: .module)
                .font(VikuFont.footnote)
                .foregroundStyle(palette.textSecondary)
        }
    }

    private func accountSubtitle(username: String?) -> String {
        let username = username.map { "@\($0)" }
        guard viewModel.accountProfileName != nil else { return username ?? authenticationDescription }
        if viewModel.needsReauthentication {
            return authenticationDescription
        }
        return [username, authenticationDescription].compactMap(\.self).joined(separator: " · ")
    }

    private var authenticationDescription: String {
        if viewModel.needsReauthentication {
            return String(localized: "Session expired", bundle: .module)
        }
        return switch viewModel.currentMethod {
        case .apiToken:
            if let token = viewModel.maskedAPIToken {
                String(localized: "API token \(token)", bundle: .module)
            } else {
                String(localized: "API Token", bundle: .module)
            }
        case .oidc:
            if let provider = viewModel.editingAccount?.signInProvider?.name {
                String(localized: "With \(provider)", bundle: .module)
            } else {
                String(localized: "Single Sign-On", bundle: .module)
            }
        case .password:
            String(localized: "Username & Password", bundle: .module)
        case .oauth:
            String(localized: "Signed in with Vikunja", bundle: .module)
        case nil:
            ""
        }
    }

    private var reauthenticationTitle: String {
        if viewModel.currentMethod == .apiToken {
            return String(localized: "Change Token", bundle: .module)
        }
        if viewModel.showsLegacyProviderName {
            if let provider = viewModel.editingAccount?.signInProvider?.name {
                return String(localized: "Sign in again with \(provider)", bundle: .module)
            }
            return String(localized: "Sign in again with SSO", bundle: .module)
        }
        return String(localized: "Sign in again", bundle: .module)
    }

    private var reauthenticationButton: some View {
        Button {
            startReauthentication()
        } label: {
            HStack(spacing: VikuSpacing.sm) {
                Text(verbatim: reauthenticationTitle)
                    .font(VikuFont.body)
                    .foregroundStyle(palette.brand)
                Spacer(minLength: 0)
                if !reauthenticationStartedFromBanner, loading.isVisible, reauthenticationSheet == nil {
                    ProgressView()
                }
            }
            .padding(.vertical, VikuSpacing.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("connection.reauthenticate")
    }

    private var alternativeSignInButton: some View {
        Button {
            isChoosingAnotherSignInMethod = true
        } label: {
            Text("Use another sign-in method", bundle: .module)
                .font(VikuFont.footnote)
                .foregroundStyle(palette.brand)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, VikuSpacing.sm)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("connection.alternativeSignIn")
        .confirmationDialog(
            Text("Use another sign-in method", bundle: .module),
            isPresented: $isChoosingAnotherSignInMethod,
            titleVisibility: .visible,
        ) {
            ForEach(viewModel.alternativeSignInMethods) { method in
                Button {
                    startReauthentication(using: method)
                } label: {
                    switch method {
                    case .password:
                        Text("Username & Password", bundle: .module)
                    case .apiToken:
                        Text("API Token", bundle: .module)
                    case let .oidc(provider):
                        Text("Continue with \(provider.name)", bundle: .module)
                    }
                }
            }
        }
    }

    private func startReauthentication(
        using alternative: ConnectionFormViewModel.AlternativeSignInMethod? = nil,
        fromBanner: Bool = false,
    ) {
        reauthenticationStartedFromBanner = fromBanner
        isNameFocused = false
        isPreparingReauthentication = true
        authenticationTask = Task {
            defer { isPreparingReauthentication = false }
            await viewModel.beginReauthentication(onNameSaved: onNameSaved)
            guard !Task.isCancelled else { return }
            let presentation = if let alternative {
                await viewModel.reauthenticate(using: alternative)
            } else {
                await viewModel.preferredReauthentication()
            }
            guard !Task.isCancelled else { return }
            switch presentation {
            case .password:
                reauthenticationSheet = .password
            case .apiToken:
                reauthenticationSheet = .apiToken
            case let .providers(providers):
                reauthenticationProviders = providers
                reauthenticationSheet = .providers
            case nil:
                if viewModel.completedSignIn == nil {
                    viewModel.finishBrowserReauthentication()
                }
            }
        }
    }

    private func dismissReauthenticationSheet() {
        isTokenVisible = false
        isPasswordVisible = false
        #if os(iOS)
        credentialSheetDetent = .medium
        #endif
        if viewModel.completedSignIn == nil {
            viewModel.cancelReauthentication()
        }
    }

    private func reauthenticationContent(_ sheet: ReauthenticationSheet) -> some View {
        NavigationStack {
            reauthenticationSheetBody(sheet)
                .navigationTitle(reauthenticationSheetTitle(sheet))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    #if os(iOS)
                    if sheet != .providers {
                        ToolbarItem(placement: .principal) {
                            reauthenticationHeading(sheet)
                        }
                    }
                    #endif
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            reauthenticationSheet = nil
                        } label: {
                            Text("Cancel", bundle: .module)
                        }
                        .disabled(viewModel.isSaving || loading.isVisible)
                    }
                }
        }
        #if os(iOS)
        .presentationDetents(
            sheet == .providers ? [.large] : [.medium, .large],
            selection: sheet == .providers ? .constant(.large) : $credentialSheetDetent,
        )
        #endif
        .interactiveDismissDisabled(viewModel.isSaving || loading.isVisible)
    }

    private func reauthenticationSheetBody(_ sheet: ReauthenticationSheet) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: VikuSpacing.md) {
                    switch sheet {
                    case .password:
                        ReauthenticationFieldFocus(shouldFocus: !viewModel.awaitingTOTP && !loading.isVisible) {
                            passwordFields(focus: $0)
                        }
                    case .apiToken:
                        ReauthenticationFieldFocus(shouldFocus: !loading.isVisible) {
                            tokenField(focus: $0)
                        }
                    case .providers:
                        Text("You'll be redirected to your provider's sign-in page to finish.", bundle: .module)
                            .font(VikuFont.footnote)
                            .foregroundStyle(palette.textSecondary)
                        ForEach(reauthenticationProviders) { provider in
                            oidcProviderButton(provider)
                        }
                    }

                    if case let .failure(message) = viewModel.validationState {
                        VikuAuthFeedbackCard(title: message)
                    }
                    if sheet != .providers {
                        submitReauthenticationButton(sheet)
                    }
                }
                .padding(VikuSpacing.md)
                .disabled(viewModel.isSaving || loading.isVisible)
            }
            .onChange(of: viewModel.awaitingTOTP) { _, isAwaiting in
                guard isAwaiting else { return }
                #if os(iOS)
                credentialSheetDetent = .large
                #endif
            }
            .task(id: viewModel.awaitingTOTP && !viewModel.isSaving && !loading.isVisible) {
                guard viewModel.awaitingTOTP, !viewModel.isSaving, !loading.isVisible else { return }
                await revealTOTPField(proxy: proxy)
            }
        }
    }

    private func reauthenticationSheetTitle(_ sheet: ReauthenticationSheet) -> String {
        switch sheet {
        case .password: String(localized: "Sign In", bundle: .module)
        case .apiToken: String(localized: "Change Token", bundle: .module)
        case .providers: reauthenticationTitle
        }
    }

    private func reauthenticationHeading(_ sheet: ReauthenticationSheet) -> some View {
        VStack(spacing: 0) {
            Text(verbatim: reauthenticationSheetTitle(sheet))
                .font(VikuFont.headline)
                .accessibilityAddTraits(.isHeader)
            if let host = viewModel.editingAccount?.baseURL.host {
                Text(verbatim: host)
                    .font(VikuFont.caption)
                    .foregroundStyle(palette.textSecondary)
                    .truncationMode(.middle)
                    .accessibilityIdentifier("connection.reauthentication.host")
            }
        }
        .lineLimit(1)
    }

    private func submitReauthenticationButton(_ sheet: ReauthenticationSheet) -> some View {
        Button {
            authenticationTask = Task { await viewModel.save() }
        } label: {
            HStack(spacing: VikuSpacing.sm) {
                Text(sheet == .apiToken
                    ? String(localized: "Save", bundle: .module)
                    : String(localized: "Sign In", bundle: .module))
                if loading.isVisible {
                    ProgressView()
                }
            }
            .font(VikuFont.headline)
            .foregroundStyle(viewModel.canSave ? palette.brandForeground : palette.textTertiary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, VikuSpacing.sm + VikuSpacing.xs)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(palette.brand)
        .disabled(!viewModel.canSave)
    }

    private var deleteConnectionButton: some View {
        Button(role: .destructive) {
            Task {
                await viewModel.prepareDeletion()
                isConfirmingDelete = true
            }
        } label: {
            HStack(spacing: VikuSpacing.sm) {
                if viewModel.isDeleting {
                    ProgressView()
                }
                Text(viewModel.isDeleting
                    ? String(localized: "Removing…", bundle: .module)
                    : String(localized: "Delete Connection", bundle: .module))
                    .font(VikuFont.body)
            }
            .foregroundStyle(palette.semanticDangerText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, VikuSpacing.md)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: VikuRadius.md))
            .contentShape(RoundedRectangle(cornerRadius: VikuRadius.md))
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isDeleting)
    }

    private var insecureConnectionToggle: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.sm - VikuSpacing.xxs) {
            Toggle(isOn: $viewModel.allowInsecureConnection) {
                FieldLabel(String(localized: "Allow Insecure Connection", bundle: .module))
            }
            .tint(palette.brand)

            if viewModel.allowInsecureConnection {
                HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.xs) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    // swiftlint:disable:next line_length
                    Text("Traffic to this instance won't be encrypted. Only use http on a trusted local network.", bundle: .module)
                }
                .font(VikuFont.caption)
                .fontWeight(.medium)
                .foregroundStyle(palette.semanticDangerText)
                .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.2), value: viewModel.allowInsecureConnection)
    }

    private var oidcProvidersSection: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.sm) {
            Text("You'll be redirected to your provider's sign-in page to finish.", bundle: .module)
                .font(VikuFont.caption)
                .foregroundStyle(palette.textSecondary)

            ForEach(viewModel.offeredOIDCProviders) { provider in
                oidcProviderButton(provider)
            }
        }
    }

    private func oidcProviderButton(_ provider: OIDCProvider) -> some View {
        Button {
            activeOIDCProviderKey = provider.key
            authenticationTask = Task { await viewModel.signInWithOIDC(provider) }
        } label: {
            Text("Continue with \(provider.name)", bundle: .module)
                .font(VikuFont.body)
                .fontWeight(.semibold)
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, VikuSpacing.sm + VikuSpacing.xxs)
                .background(
                    palette.fieldBackground,
                    in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous),
                )
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.canSignInWithOIDC)
        .overlay(alignment: .trailing) {
            if loading.isVisible, activeOIDCProviderKey == provider.key {
                ProgressView().padding(.trailing, VikuSpacing.md)
            }
        }
        .opacity(viewModel.canSignInWithOIDC ? 1 : 0.5)
    }

    private var usesProminentCredentialFields: Bool {
        reauthenticationSheet != nil
    }

    private var credentialFieldVerticalPadding: CGFloat {
        usesProminentCredentialFields ? VikuSpacing.md + VikuSpacing.xxs : VikuSpacing.sm + VikuSpacing.xxs
    }

    private func passwordFields(focus: FocusState<Bool>.Binding? = nil) -> some View {
        VStack(alignment: .leading, spacing: VikuSpacing.md) {
            VikuInputField(
                label: usesProminentCredentialFields
                    ? String(localized: "Username or email", bundle: .module)
                    : String(localized: "Username", bundle: .module),
                text: $viewModel.username,
                placeholder: String(localized: "your-username", bundle: .module),
                verticalPadding: credentialFieldVerticalPadding,
                usesProminentBackground: usesProminentCredentialFields,
            )
            #if os(iOS)
            .textContentType(.username)
            .textInputAutocapitalization(.never)
            #endif
            .autocorrectionDisabled()
            // The login name may have changed on the server; the verified user ID must still match.

            passwordField(focus: focus)

            if viewModel.awaitingTOTP {
                twoFactorField
                    .id("totpField")
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: viewModel.awaitingTOTP)
    }

    private var twoFactorField: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.sm) {
            VikuInputField(
                label: String(localized: "Two-Factor Code", bundle: .module),
                text: $viewModel.totpPasscode,
                placeholder: String(localized: "123456", bundle: .module),
                verticalPadding: credentialFieldVerticalPadding,
                usesProminentBackground: usesProminentCredentialFields,
                hasError: viewModel.rejectedTOTP,
                focus: $isTOTPFocused,
            )
            #if os(iOS)
            .textContentType(.oneTimeCode)
            .keyboardType(.numberPad)
            #endif
            .autocorrectionDisabled()

            if viewModel.rejectedTOTP {
                VikuAuthFeedbackCard(
                    title: String(localized: "Incorrect code.", bundle: .module),
                    detail: String(localized: "Try a new code from your authenticator app.", bundle: .module),
                )
            }
        }
    }

    private func passwordField(focus: FocusState<Bool>.Binding?) -> some View {
        VikuInputField(
            label: String(localized: "Password", bundle: .module),
            text: $viewModel.password,
            placeholder: String(localized: "••••••••", bundle: .module),
            isSecure: !isPasswordVisible,
            trailingSystemImage: isPasswordVisible ? "eye.slash" : "eye",
            trailingAction: { isPasswordVisible.toggle() },
            trailingAccessibilityLabel: isPasswordVisible
                ? Text("Hide password", bundle: .module)
                : Text("Show password", bundle: .module),
            verticalPadding: credentialFieldVerticalPadding,
            usesProminentBackground: usesProminentCredentialFields,
            focus: focus,
        )
        #if os(iOS)
        .textContentType(.password)
        .textInputAutocapitalization(.never)
        #endif
        .autocorrectionDisabled()
    }

    private func tokenField(focus: FocusState<Bool>.Binding? = nil) -> some View {
        VikuInputField(
            label: String(localized: "API Token", bundle: .module),
            text: $viewModel.apiToken,
            placeholder: String(localized: "vkj_...", bundle: .module),
            isSecure: !isTokenVisible,
            hint: String(localized: "Generate it on your Vikunja instance: Settings → API Tokens.", bundle: .module),
            trailingSystemImage: isTokenVisible ? "eye.slash" : "eye",
            trailingAction: { isTokenVisible.toggle() },
            trailingAccessibilityLabel: isTokenVisible
                ? Text("Hide token", bundle: .module)
                : Text("Show token", bundle: .module),
            verticalPadding: credentialFieldVerticalPadding,
            usesProminentBackground: usesProminentCredentialFields,
            focus: focus,
        )
        #if os(iOS)
        .textInputAutocapitalization(.never)
        #endif
        .autocorrectionDisabled()
    }

    private var testConnectionButton: some View {
        Button {
            authenticationTask = Task { await viewModel.testConnection() }
        } label: {
            HStack(spacing: VikuSpacing.sm) {
                if loading.isVisible {
                    ProgressView()
                }
                Text(viewModel.isSaving
                    ? String(localized: "Testing connection…", bundle: .module)
                    : String(localized: "Test Connection", bundle: .module))
                    .font(VikuFont.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, VikuSpacing.md + VikuSpacing.xs)
            .contentShape(Rectangle())
            .background(palette.fieldBackground, in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.canTestConnection)
        .opacity(viewModel.canTestConnection ? 1 : 0.5)
    }

    private var saveButton: some View {
        Button {
            authenticationTask = Task { await viewModel.save() }
        } label: {
            Text(viewModel.isEditing
                ? String(localized: "Save Connection", bundle: .module)
                : String(localized: "Save and Connect", bundle: .module))
                .font(VikuFont.body)
                .fontWeight(.bold)
                .foregroundStyle(palette.brandForeground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, VikuSpacing.md + VikuSpacing.xs)
                .contentShape(Rectangle())
                .background(
                    palette.brand,
                    in: RoundedRectangle(cornerRadius: VikuRadius.md, style: .continuous),
                )
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.canSave)
        .overlay(alignment: .trailing) {
            if loading.isVisible, !viewModel.showsCredentials {
                ProgressView().padding(.trailing, VikuSpacing.md)
            }
        }
        .opacity(viewModel.canSave ? 1 : 0.4)
    }
}

/// Owns focus inside the presented sheet's focus system.
private struct ReauthenticationFieldFocus<Content: View>: View {
    @FocusState private var isFocused: Bool
    let shouldFocus: Bool
    let content: (FocusState<Bool>.Binding) -> Content

    var body: some View {
        content($isFocused)
            .defaultFocus($isFocused, shouldFocus)
            .task(id: shouldFocus) {
                guard shouldFocus else { return }
                #if os(iOS)
                // The keyboard can attach once the presentation has settled.
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                #endif
                isFocused = true
            }
    }
}

private struct FieldLabel: View {
    let title: String

    @Environment(\.vikuPalette) private var palette

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(verbatim: title)
            .font(VikuFont.footnote)
            .fontWeight(.semibold)
            .foregroundStyle(palette.textSecondary)
    }
}

/// A labeled single-line text field in a rounded field surface — the shared
/// shape behind "Connection Name" and "Instance URL".
private struct FormField: View {
    let label: String
    let placeholder: String
    @Binding var text: String

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.sm - VikuSpacing.xxs) {
            FieldLabel(label)
            TextField(placeholder, text: $text)
                .font(VikuFont.body)
                .padding(.horizontal, VikuSpacing.md - VikuSpacing.xxs)
                .padding(.vertical, VikuSpacing.sm + VikuSpacing.xxs)
                .background(
                    palette.fieldBackground,
                    in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous),
                )
        }
    }
}

/// Same tinted-card language as `Projects`' `CreateProjectSheetView` save
/// error banner — duplicated rather than shared since the design system has
/// no reusable banner component yet, and this one also covers a success
/// state theirs doesn't need.
private struct StatusBanner: View {
    enum Style { case success, danger }

    let style: Style
    let message: String

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: VikuSpacing.sm - VikuSpacing.xxs) {
            Image(systemName: style == .success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(foreground)
            Text(verbatim: message)
                .font(VikuFont.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(foreground)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, VikuSpacing.md - VikuSpacing.xxs)
        .padding(.vertical, VikuSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background.opacity(0.12), in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous))
    }

    private var foreground: Color {
        style == .success ? palette.semanticSuccessText : palette.semanticDangerText
    }

    private var background: Color {
        style == .success ? palette.semanticSuccess : palette.semanticDanger
    }
}

#if os(iOS)
/// Invisible helper that calls `onSettled` once, after the push transition
/// bringing this view onto its `UINavigationController` has actually
/// finished animating - not when it starts. Goes straight to UIKit's
/// `transitionCoordinator` since SwiftUI has no reliable equivalent for
/// `NavigationStack` push/pop transitions.
private struct PushTransitionSettledDetector: UIViewControllerRepresentable {
    let onSettled: () -> Void

    func makeUIViewController(context: Context) -> DetectorViewController {
        let controller = DetectorViewController()
        controller.onSettled = onSettled
        return controller
    }

    func updateUIViewController(_ uiViewController: DetectorViewController, context: Context) {}

    final class DetectorViewController: UIViewController {
        var onSettled: (() -> Void)?
        private var hasFired = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            guard !hasFired else { return }
            guard let coordinator = transitionCoordinator else {
                hasFired = true
                onSettled?()
                return
            }
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                guard let self, !self.hasFired else { return }
                hasFired = true
                onSettled?()
            }
        }
    }
}
#endif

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
struct ConnectionFormView: View {
    @State private var viewModel: ConnectionFormViewModel
    let router: AppRouter
    @State private var isTokenVisible = false
    @State private var isPasswordVisible = false
    @State private var isConfirmingDelete = false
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
    init(makeViewModel: @escaping () -> ConnectionFormViewModel, router: AppRouter) {
        _viewModel = State(initialValue: makeViewModel())
        self.router = router
    }

    var body: some View {
        sessionPresentation(ScrollViewReader { proxy in
            scrollContent(proxy: proxy)
        })
        .onDisappear { authenticationTask?.cancel() }
    }

    private func scrollContent(proxy: ScrollViewProxy) -> some View {
        ScrollView {
            formFields
                .padding(VikuSpacing.md)
        }
        .background(palette.pageBackground)
        .navigationTitle(
            viewModel.isEditing
                ? Text("Edit Connection", bundle: .module)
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
        .task(id: "\(viewModel.urlText)-\(viewModel.showsCredentials)") {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await viewModel.checkLocalAuthAvailability()
        }
        .onChange(of: viewModel.awaitingTOTP) { _, isAwaiting in
            guard isAwaiting else { return }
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
            .onChange(of: viewModel.isSaving, initial: true) { _, saving in
                loading.setLoading(saving)
            }
            .task(id: loading.nextUpdate) {
                guard let next = loading.nextUpdate else { return }
                do { try await ContinuousClock().sleep(until: next) } catch { return }
                loading.advance()
            }
            .onChange(of: viewModel.savedAccount) { _, saved in
                loading.setLoading(viewModel.isSaving)
                if saved != nil, !loading.isVisible {
                    viewModel.finishSavePresentation()
                    router.pop()
                }
            }
            .onChange(of: loading.isVisible) { _, visible in
                if !visible, viewModel.savedAccount != nil {
                    viewModel.finishSavePresentation()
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
        try? await Task.sleep(for: .milliseconds(50))
        withAnimation(.smooth(duration: 0.3)) {
            proxy.scrollTo("totpField", anchor: .center)
        }
        try? await Task.sleep(for: .milliseconds(300))
        isTOTPFocused = true
    }

    @ViewBuilder
    private var deleteConfirmationActions: some View {
        Button(role: .destructive) {
            Task {
                if await viewModel.deleteConnection() {
                    router.pop()
                }
            }
        } label: {
            Text("Remove Connection", bundle: .module)
        }
        Button(role: .cancel) {} label: {
            Text("Cancel", bundle: .module)
        }
    }

    @ViewBuilder
    private var deleteConfirmationMessage: some View {
        if viewModel.notificationsEnabledForThisConnection {
            Text("This will also turn off push notifications and delete its webhooks.", bundle: .module)
        }
    }

    private var formFields: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.lg) {
            VStack(alignment: .leading, spacing: VikuSpacing.md) {
                FormField(
                    label: String(localized: "Connection Name", bundle: .module),
                    placeholder: String(localized: "e.g. Office Server", bundle: .module),
                    text: $viewModel.displayName,
                )
                .focused($isNameFocused)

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
                .disabled(viewModel.isEditing)

                if viewModel.isEditing {
                    connectionIdentity
                }

                if !viewModel.isEditing, viewModel.urlUsesInsecureScheme {
                    insecureConnectionToggle
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if viewModel.showsCredentials, viewModel.offersOAuth {
                    instanceSignInSection
                        .transition(.opacity)
                } else if viewModel.showsCredentials {
                    AuthMethodAccordion(
                        expanded: $viewModel.credentialMode,
                        isPasswordEnabled: viewModel.offersPassword,
                        isOIDCEnabled: !viewModel.offeredOIDCProviders.isEmpty,
                        currentMethod: viewModel.currentMethod,
                        apiToken: { tokenField },
                        password: { passwordFields },
                        oidc: { oidcProvidersSection },
                    )
                    .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.28), value: viewModel.urlUsesInsecureScheme)
            .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: viewModel.offersOAuth)

            if showsTestConnection {
                testConnectionButton
            }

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

            if showsSave {
                saveButton
            }

            if viewModel.isEditing {
                deleteConnectionButton
            }
        }
        .disabled(viewModel.isSaving || loading.isVisible)
        .animation(reduceMotion ? nil : .smooth, value: viewModel.showsCredentials)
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
                tokenField
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var connectionIdentity: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.sm) {
            if let username = viewModel.fixedUsername {
                FieldLabel(String(localized: "Username", bundle: .module))
                Text(verbatim: username)
                    .font(VikuFont.body)
            }
            Text("To use another account or server, add a new connection.", bundle: .module)
                .font(VikuFont.caption)
                .foregroundStyle(palette.textSecondary)
            if !viewModel.isReauthenticating {
                reauthenticationButton
                    .padding(.top, VikuSpacing.xs)
            }
        }
    }

    private var reauthenticationButton: some View {
        Button {
            viewModel.isReauthenticating = true
        } label: {
            HStack(spacing: VikuSpacing.sm) {
                Image(systemName: "key.fill")
                    .foregroundStyle(palette.brand)
                Text("Sign in again", bundle: .module)
                    .foregroundStyle(palette.textPrimary)
                Spacer(minLength: VikuSpacing.sm)
                Image(systemName: "chevron.down")
                    .font(VikuFont.footnote)
                    .foregroundStyle(palette.textSecondary)
            }
            .font(VikuFont.body.weight(.semibold))
            .padding(VikuSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                palette.fieldBackground,
                in: RoundedRectangle(cornerRadius: VikuRadius.md, style: .continuous),
            )
            .contentShape(RoundedRectangle(cornerRadius: VikuRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("connection.reauthenticate")
    }

    private var deleteConnectionButton: some View {
        Button(role: .destructive) {
            isConfirmingDelete = true
        } label: {
            HStack(spacing: VikuSpacing.sm) {
                if viewModel.isDeleting {
                    ProgressView()
                }
                Text(viewModel.isDeleting
                    ? String(localized: "Removing…", bundle: .module)
                    : String(localized: "Delete Connection", bundle: .module))
                    .font(VikuFont.body)
                    .fontWeight(.bold)
                    .foregroundStyle(palette.semanticDanger)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, VikuSpacing.sm)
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

    private var passwordFields: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.md) {
            FormField(
                label: String(localized: "Username", bundle: .module),
                placeholder: String(localized: "your-username", bundle: .module),
                text: $viewModel.username,
            )
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .autocorrectionDisabled()
            // The login name may have changed on the server; the verified user ID must still match.

            passwordField

            if viewModel.awaitingTOTP {
                FormField(
                    label: String(localized: "Two-Factor Code", bundle: .module),
                    placeholder: String(localized: "123456", bundle: .module),
                    text: $viewModel.totpPasscode,
                )
                .focused($isTOTPFocused)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .id("totpField")
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.smooth(duration: 0.28), value: viewModel.awaitingTOTP)
    }

    private var passwordField: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.sm - VikuSpacing.xxs) {
            FieldLabel(String(localized: "Password", bundle: .module))

            HStack(spacing: VikuSpacing.sm) {
                Group {
                    if isPasswordVisible {
                        TextField(String(localized: "••••••••", bundle: .module), text: $viewModel.password)
                    } else {
                        SecureField(String(localized: "••••••••", bundle: .module), text: $viewModel.password)
                    }
                }
                .font(VikuFont.body)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()

                Button {
                    isPasswordVisible.toggle()
                } label: {
                    Image(systemName: isPasswordVisible ? "eye.slash" : "eye")
                        .foregroundStyle(palette.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    isPasswordVisible
                        ? Text("Hide password", bundle: .module)
                        : Text("Show password", bundle: .module),
                )
            }
            .padding(.horizontal, VikuSpacing.md - VikuSpacing.xxs)
            .padding(.vertical, VikuSpacing.sm + VikuSpacing.xxs)
            .background(palette.fieldBackground, in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous))
        }
    }

    private var tokenField: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.sm - VikuSpacing.xxs) {
            FieldLabel(String(localized: "API Token", bundle: .module))

            HStack(spacing: VikuSpacing.sm) {
                Group {
                    if isTokenVisible {
                        TextField(String(localized: "vkj_...", bundle: .module), text: $viewModel.apiToken)
                    } else {
                        SecureField(String(localized: "vkj_...", bundle: .module), text: $viewModel.apiToken)
                    }
                }
                .font(VikuFont.body)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()

                Button {
                    isTokenVisible.toggle()
                } label: {
                    Image(systemName: isTokenVisible ? "eye.slash" : "eye")
                        .foregroundStyle(palette.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    isTokenVisible
                        ? Text("Hide token", bundle: .module)
                        : Text("Show token", bundle: .module),
                )
            }
            .padding(.horizontal, VikuSpacing.md - VikuSpacing.xxs)
            .padding(.vertical, VikuSpacing.sm + VikuSpacing.xxs)
            .background(palette.fieldBackground, in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous))

            Text("Generate it on your Vikunja instance: Settings → API Tokens.", bundle: .module)
                .font(VikuFont.caption)
                .foregroundStyle(palette.textTertiary)
        }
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

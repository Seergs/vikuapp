import SwiftUI
import VikuDesignSystem
import VikunjaCore

/// "Add a connection" screen. Purely presentational — all validation, probing
/// and persistence live in `InstanceSetupViewModel`, so future UI-only changes
/// (copy, styling, layout, button count) only ever touch this file.
public struct InstanceSetupView: View {
    @State private var viewModel: InstanceSetupViewModel
    @State private var isTokenVisible = false
    @State private var isPasswordVisible = false
    /// Reveals the API token field under the instance sign-in, the one
    /// alternative kept when the instance has its own sign-in page.
    @State private var isUsingAPIToken = false
    @FocusState private var isTOTPFocused: Bool
    @Environment(\.vikuPalette) private var palette
    private let onConnectionSaved: (InstanceAccount) -> Void

    /// Takes a factory rather than an already-built view model — both call
    /// sites (`RootView`, the dev-only `OnboardingPreviewView`) construct
    /// this directly inside a plain `body` branch, which SwiftUI can
    /// re-evaluate independently of this view's own identity (see
    /// `ConnectionsListView`'s `init` doc comment in Settings for the full
    /// mechanism). Building the view model inside `@State`'s `init` means
    /// SwiftUI only uses `makeViewModel()`'s result the first time this
    /// screen's identity is created, so a re-render mid-onboarding can't
    /// silently reset whatever the person has typed.
    public init(makeViewModel: @escaping () -> InstanceSetupViewModel, onConnectionSaved: @escaping (InstanceAccount) -> Void) {
        _viewModel = State(initialValue: makeViewModel())
        self.onConnectionSaved = onConnectionSaved
    }

    public var body: some View {
        ScrollViewReader { proxy in
            scrollContent(proxy: proxy)
        }
    }

    private func scrollContent(proxy: ScrollViewProxy) -> some View {
        ScrollView {
            VStack(spacing: VikuSpacing.lg) {
                header
                fields

                if showsTestConnection {
                    testConnectionButton
                }

                if let statusText {
                    statusBanner(text: statusText, isSuccess: viewModel.validationState == .success)
                }

                if showsSave {
                    saveButton
                }
            }
            .padding(VikuSpacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .hideNavigationBar()
        .task { await viewModel.loadSavedAccounts() }
        .task(id: viewModel.urlText) {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await viewModel.checkLocalAuthAvailability()
        }
        .onChange(of: viewModel.savedAccount) { _, savedAccount in
            if let savedAccount {
                onConnectionSaved(savedAccount)
            }
        }
        .onChange(of: viewModel.awaitingTOTP) { _, isAwaiting in
            guard isAwaiting else { return }
            Task {
                // Let the field's insertion transition commit before scrolling to
                // it, otherwise `scrollTo` targets an anchor that isn't laid out yet.
                try? await Task.sleep(for: .milliseconds(50))
                withAnimation(.smooth(duration: 0.3)) {
                    proxy.scrollTo("totpField", anchor: .center)
                }
                try? await Task.sleep(for: .milliseconds(300))
                isTOTPFocused = true
            }
        }
    }

    private var header: some View {
        VStack(spacing: VikuSpacing.md) {
            RoundedRectangle(cornerRadius: VikuRadius.lg, style: .continuous)
                .fill(palette.brand)
                .frame(width: 64, height: 64)
                .overlay {
                    Image(systemName: "checkmark")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(palette.brandForeground)
                }

            VStack(spacing: VikuSpacing.xs) {
                Text("Connect your instance", bundle: .module)
                    .font(VikuFont.title2)
                    .fontWeight(.heavy)

                Text(
                    "This app connects to your own Vikunja server. Enter your instance's details to get started.",
                    bundle: .module,
                )
                .font(VikuFont.subheadline)
                .fontWeight(.medium)
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(.center)
            }
        }
        .padding(.top, VikuSpacing.lg)
    }

    private var fields: some View {
        VStack(spacing: VikuSpacing.md) {
            InstanceSetupField(
                label: String(localized: "Connection name", bundle: .module),
                identifier: "onboarding.displayName",
                text: $viewModel.displayName,
                placeholder: String(localized: "e.g. Office server", bundle: .module),
            )
            .autocapitalized(.words)

            InstanceSetupField(
                label: String(localized: "Instance URL", bundle: .module),
                identifier: "onboarding.url",
                text: $viewModel.urlText,
                placeholder: String(localized: "https://tasks.example.com", bundle: .module),
            )
            .autocapitalized(.never)
            .autocorrectionDisabled()
            .keyboardTypeURL()

            if viewModel.urlUsesInsecureScheme {
                insecureConnectionToggle
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if viewModel.offersOAuth {
                instanceSignInSection
                    .transition(.opacity)
            } else {
                AuthMethodAccordion(
                    expanded: $viewModel.credentialMode,
                    isPasswordEnabled: viewModel.offersPassword,
                    isOIDCEnabled: !viewModel.offeredOIDCProviders.isEmpty,
                    apiToken: { apiTokenField },
                    password: { passwordFields },
                    oidc: { oidcProvidersSection },
                )
                .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.28), value: viewModel.urlUsesInsecureScheme)
        .animation(.smooth(duration: 0.28), value: viewModel.offersOAuth)
    }

    /// The instance's own sign-in page, offered instead of the access-method
    /// cards when the instance has one: it handles password, single sign-on
    /// and two-factor itself. An API token stays one tap away.
    private var instanceSignInSection: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.md) {
            Button {
                Task { await viewModel.signInWithOAuth() }
            } label: {
                Text("Sign In", bundle: .module)
                    .font(VikuFont.body)
                    .fontWeight(.bold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, VikuSpacing.md + VikuSpacing.xs)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.brandForeground)
            .background(palette.brand, in: RoundedRectangle(cornerRadius: VikuRadius.md, style: .continuous))
            .opacity(viewModel.canSignInWithOAuth ? 1 : 0.4)
            .disabled(!viewModel.canSignInWithOAuth)
            .accessibilityIdentifier("onboarding.signIn")

            Text("You'll finish signing in on your instance's own page.", bundle: .module)
                .font(VikuFont.caption)
                .foregroundStyle(palette.textSecondary)

            Button {
                withAnimation(.smooth(duration: 0.28)) { isUsingAPIToken.toggle() }
            } label: {
                Text(isUsingAPIToken
                    ? String(localized: "Hide API token", bundle: .module)
                    : String(localized: "Use an API token instead", bundle: .module))
                    .font(VikuFont.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.brand)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("onboarding.useAPIToken")

            if isUsingAPIToken {
                apiTokenField
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    /// Testing the connection is how the access-method cards learn what the
    /// server offers; the instance sign-in checks the server itself.
    private var showsTestConnection: Bool {
        !viewModel.offersOAuth && viewModel.credentialMode != .oidc
    }

    private var showsSave: Bool {
        viewModel.offersOAuth ? isUsingAPIToken : viewModel.credentialMode != .oidc
    }

    private var insecureConnectionToggle: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.xs) {
            Toggle(isOn: $viewModel.allowInsecureConnection) {
                Text("Allow insecure connection", bundle: .module)
                    .font(VikuFont.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.textSecondary)
            }
            .tint(palette.brand)
            .accessibilityIdentifier("onboarding.allowInsecureConnection")

            if viewModel.allowInsecureConnection {
                HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.xs) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(
                        "Traffic to this instance won't be encrypted. Only use http on a trusted local network.",
                        bundle: .module,
                    )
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
            Task { await viewModel.signInWithOIDC(provider) }
        } label: {
            Text("Continue with \(provider.name)", bundle: .module)
                .font(VikuFont.subheadline)
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .padding(.vertical, VikuSpacing.md)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .background(palette.fieldBackground, in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous))
        .opacity(viewModel.canSignInWithOIDC ? 1 : 0.5)
        .disabled(!viewModel.canSignInWithOIDC)
    }

    private var apiTokenField: some View {
        InstanceSetupField(
            label: String(localized: "API token", bundle: .module),
            identifier: "onboarding.apiToken",
            text: $viewModel.apiToken,
            placeholder: String(localized: "vkj_...", bundle: .module),
            isSecure: !isTokenVisible,
            hint: String(localized: "Generate one on your Vikunja instance: Settings → API Tokens.", bundle: .module),
            trailingSystemImage: isTokenVisible ? "eye.slash" : "eye",
            trailingAction: { isTokenVisible.toggle() },
        )
        .autocapitalized(.never)
        .autocorrectionDisabled()
    }

    private var passwordFields: some View {
        VStack(spacing: VikuSpacing.md) {
            InstanceSetupField(
                label: String(localized: "Username", bundle: .module),
                identifier: "onboarding.username",
                text: $viewModel.username,
                placeholder: String(localized: "your-username", bundle: .module),
            )
            .autocapitalized(.never)
            .autocorrectionDisabled()

            InstanceSetupField(
                label: String(localized: "Password", bundle: .module),
                identifier: "onboarding.password",
                text: $viewModel.password,
                placeholder: String(localized: "••••••••", bundle: .module),
                isSecure: !isPasswordVisible,
                trailingSystemImage: isPasswordVisible ? "eye.slash" : "eye",
                trailingAction: { isPasswordVisible.toggle() },
            )
            .autocapitalized(.never)
            .autocorrectionDisabled()

            if viewModel.awaitingTOTP {
                InstanceSetupField(
                    label: String(localized: "Two-factor code", bundle: .module),
                    identifier: "onboarding.totp",
                    text: $viewModel.totpPasscode,
                    placeholder: String(localized: "123456", bundle: .module),
                    hint: String(localized: "Enter the current code from your authenticator app.", bundle: .module),
                )
                .focused($isTOTPFocused)
                .autocapitalized(.never)
                .autocorrectionDisabled()
                .id("totpField")
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.smooth(duration: 0.28), value: viewModel.awaitingTOTP)
    }

    private var testConnectionButton: some View {
        Button {
            Task { await viewModel.testConnection() }
        } label: {
            HStack(spacing: VikuSpacing.sm) {
                if viewModel.isSaving {
                    ProgressView()
                }
                Text(viewModel.isSaving
                    ? String(localized: "Testing connection…", bundle: .module)
                    : String(localized: "Test Connection", bundle: .module))
                    .font(VikuFont.subheadline)
                    .fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, VikuSpacing.md + VikuSpacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .background(palette.fieldBackground, in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous))
        .opacity(viewModel.canTestConnection ? 1 : 0.5)
        .disabled(!viewModel.canTestConnection || viewModel.isSaving)
        .accessibilityIdentifier("onboarding.testConnection")
    }

    private func statusBanner(text: String, isSuccess: Bool) -> some View {
        let backgroundTint = isSuccess ? palette.semanticSuccess : palette.semanticDanger
        let textTint = isSuccess ? palette.semanticSuccessText : palette.semanticDangerText
        return HStack(spacing: VikuSpacing.sm) {
            Image(systemName: isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            Text(verbatim: text)
                .font(VikuFont.footnote)
                .fontWeight(.semibold)
                .accessibilityIdentifier("onboarding.status")
        }
        .foregroundStyle(textTint)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, VikuSpacing.md)
        .padding(.vertical, VikuSpacing.sm)
        .background(backgroundTint.opacity(0.12), in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous))
    }

    private var saveButton: some View {
        Button {
            Task { await viewModel.saveConnection() }
        } label: {
            Text("Save & Continue", bundle: .module)
                .font(VikuFont.body)
                .fontWeight(.bold)
                .frame(maxWidth: .infinity)
                .padding(.vertical, VikuSpacing.md + VikuSpacing.xs)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.brandForeground)
        .background(palette.brand, in: RoundedRectangle(cornerRadius: VikuRadius.md, style: .continuous))
        .opacity(viewModel.canSave ? 1 : 0.4)
        .disabled(!viewModel.canSave || viewModel.isSaving)
        .accessibilityIdentifier("onboarding.save")
    }

    private var statusText: String? {
        switch viewModel.validationState {
        case .idle, .validating:
            nil
        case .success:
            String(localized: "Connection successful.", bundle: .module)
        case let .failure(message):
            message
        }
    }
}

/// A single labeled input row: label above a rounded field-background box,
/// with an optional trailing icon button (e.g. show/hide the API token) and
/// an optional hint line below.
private struct InstanceSetupField: View {
    let label: String
    /// Stable UI-test handle for the input itself; not user-facing.
    let identifier: String
    @Binding var text: String
    var placeholder: String
    var isSecure: Bool = false
    var hint: String?
    var trailingSystemImage: String?
    var trailingAction: (() -> Void)?

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.xs) {
            Text(verbatim: label)
                .font(VikuFont.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(palette.textSecondary)

            HStack(spacing: VikuSpacing.sm) {
                Group {
                    if isSecure {
                        SecureField(placeholder, text: $text)
                    } else {
                        TextField(placeholder, text: $text)
                    }
                }
                .font(VikuFont.body)
                .accessibilityIdentifier(identifier)

                if let trailingSystemImage, let trailingAction {
                    Button(action: trailingAction) {
                        Image(systemName: trailingSystemImage)
                            .font(.system(size: 14))
                            .foregroundStyle(palette.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, VikuSpacing.md)
            .padding(.vertical, VikuSpacing.sm + VikuSpacing.xxs)
            .background(palette.fieldBackground, in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous))

            if let hint {
                Text(verbatim: hint)
                    .font(VikuFont.caption)
                    .foregroundStyle(palette.textSecondary)
            }
        }
    }
}

/// `textInputAutocapitalization`/`keyboardType` are iOS/watchOS-only, but this
/// package also builds for macOS to run its tests — these no-op there.
private extension View {
    @ViewBuilder
    func autocapitalized(_ style: TextInputAutocapitalizationStyle) -> some View {
        #if os(iOS)
        textInputAutocapitalization(style)
        #else
        self
        #endif
    }

    @ViewBuilder
    func keyboardTypeURL() -> some View {
        #if os(iOS)
        keyboardType(.URL)
        #else
        self
        #endif
    }

    @ViewBuilder
    func hideNavigationBar() -> some View {
        #if os(iOS)
        toolbar(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }
}

#if os(iOS)
private typealias TextInputAutocapitalizationStyle = TextInputAutocapitalization
#else
private enum TextInputAutocapitalizationStyle {
    case never
    case words
}
#endif

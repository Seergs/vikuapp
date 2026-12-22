import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuUI

struct OnboardingSignInView: View {
    let host: String
    let serverInfo: VikunjaServerInfo
    @Bindable var viewModel: InstanceSetupViewModel
    let onSignedIn: () -> Void
    let onVerificationNeeded: () -> Void

    @Environment(\.vikuPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isUsernameFocused: Bool
    @FocusState private var isPasswordFocused: Bool
    @FocusState private var isTokenFocused: Bool
    @State private var showsToken = false
    @State private var showsPassword = false
    @State private var revealsToken = false
    @State private var showsError = false
    @State private var loading = LoadingPresentation(revealDelay: .zero)
    @State private var submission: Submission?
    @State private var didFinish = false
    @State private var showsCredentialError = false

    private enum Submission: Equatable {
        case credentials
        case oidc(OIDCProvider)
        case oauth
    }

    var body: some View {
        ScrollViewReader { scroll in
            form
                .onChange(of: signInFailure) { _, message in
                    guard message != nil else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                        scroll.scrollTo("onboarding.signInError", anchor: .bottom)
                    }
                }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if usesInstancePage {
                instancePageActions
            } else if showsToken || serverInfo.localAuthEnabled || loading.isVisible {
                submitButton
            }
        }
        .background(palette.pageBackground)
        .foregroundStyle(palette.textPrimary)
        .task(id: submission) {
            guard let submission else { return }
            switch submission {
            case .credentials:
                await viewModel.saveConnection()
            case let .oidc(provider):
                await viewModel.signInWithOIDC(provider)
            case .oauth:
                await viewModel.signInWithOAuth()
            }
            guard !Task.isCancelled else { return }
            self.submission = nil
            loading.setLoading(false)
            advanceIfReady()
        }
        .task(id: loading.nextUpdate) {
            guard let next = loading.nextUpdate else { return }
            do { try await ContinuousClock().sleep(until: next) } catch { return }
            guard !Task.isCancelled else { return }
            loading.advance()
        }
        .onChange(of: loading.isVisible) { _, visible in
            if !visible {
                advanceIfReady()
            }
        }
        .onChange(of: isFinishingConnection) { _, finishing in
            guard finishing else { return }
            loading = LoadingPresentation(revealDelay: .zero)
            loading.setLoading(true)
        }
        .onAppear {
            viewModel.cancelTOTPChallenge()
            didFinish = false
        }
        .onboardingAutofocus(when: serverInfo.localAuthEnabled && !showsToken && !usesInstancePage) {
            guard !isPasswordFocused, !isBusy else { return }
            isUsernameFocused = true
        }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VikuSpacing.lg) {
                introduction

                if usesInstancePage {
                    OnboardingInstancePageGuide()
                } else {
                    credentialOptions
                }

                if let signInFailure {
                    OnboardingAuthErrorCard(
                        title: signInFailure,
                        detail: signInFailureDetail,
                        severity: couldNotFinishConnection ? .warning : .error,
                    )
                    .id("onboarding.signInError")
                }

                if showsToken {
                    OnboardingAPITokenWarningCard()
                }
            }
            .padding(VikuSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeOut(duration: 0.22), value: signInFailure)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var credentialOptions: some View {
        VStack(spacing: VikuSpacing.md) {
            if showsToken {
                tokenForm
            } else {
                if serverInfo.localAuthEnabled {
                    passwordForm

                    if !serverInfo.oidcProviders.isEmpty {
                        divider
                    }
                }

                ForEach(serverInfo.oidcProviders) { provider in
                    providerButton(provider)
                }
            }

            alternativeButton
        }
        .disabled(isBusy)
    }

    private var alternativeButton: some View {
        Button {
            showsToken.toggle()
            showsError = false
            viewModel.credentialMode = showsToken || !viewModel.offersPassword ? .apiToken : .password
        } label: {
            if showsToken {
                Text("Sign in another way", bundle: .module)
            } else {
                Text("Use an API token", bundle: .module)
            }
        }
        .font(VikuFont.subheadline.weight(.semibold))
        .foregroundStyle(isBusy ? palette.textSecondary : palette.brand)
        .controlSize(.large)
        .tint(palette.brand)
    }

    /// The server has its own sign-in page, which replaces the password form
    /// and provider buttons. The API token form stays available.
    private var usesInstancePage: Bool {
        viewModel.offersOAuth && !showsToken
    }

    /// The person is back from the instance's page and the connection is
    /// being finished.
    private var isFinishingConnection: Bool {
        submission == .oauth && viewModel.returnedFromOAuth
    }

    private var couldNotFinishConnection: Bool {
        usesInstancePage && viewModel.returnedFromOAuth
    }

    private var signInFailure: String? {
        guard !isBusy, showsError, case let .failure(message) = viewModel.validationState else { return nil }
        if couldNotFinishConnection {
            return String(localized: "We couldn’t finish connecting.", bundle: .module)
        }
        if showsRejectedAPIToken {
            return String(localized: "This token is invalid or has expired.", bundle: .module)
        }
        return message
    }

    private var showsRejectedAPIToken: Bool {
        showsToken && showsCredentialError && viewModel.rejectedAPIToken
    }

    private var signInFailureDetail: String? {
        if couldNotFinishConnection {
            return String(
                localized: "You signed in fine, but \(host) didn’t respond at the end. Try again.",
                bundle: .module,
            )
        }
        if showsRejectedAPIToken {
            return String(localized: "Create a new one in Vikunja.", bundle: .module)
        }
        guard showsCredentialError, !showsToken, viewModel.rejectedPassword else { return nil }
        return String(localized: "If you forgot your password, reset it on your Vikunja website.", bundle: .module)
    }

    private var credentialFieldsHaveError: Bool {
        showsCredentialError && signInFailure != nil
    }

    private var isBusy: Bool {
        didFinish || submission != nil || viewModel.isSaving || loading.isVisible
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.sm) {
            OnboardingHostChip(host: host)

            Text("Sign in", bundle: .module)
                .font(VikuFont.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)

            Group {
                if showsToken {
                    let chevron = Text(Image(systemName: "chevron.right")).font(VikuFont.caption2.weight(.semibold))
                    Text("Paste a token created in Vikunja \(chevron) Settings \(chevron) API Tokens.", bundle: .module)
                        .accessibilityLabel(
                            Text("Paste a token created in Vikunja, Settings, API Tokens.", bundle: .module),
                        )
                        .accessibilityIdentifier("onboarding.apiTokenPath")
                } else if usesInstancePage {
                    Text("You do it on your Vikunja page, not in Viku.", bundle: .module)
                } else {
                    Text("Use the same account you use on the Vikunja website.", bundle: .module)
                }
            }
            .font(VikuFont.body)
            .foregroundStyle(palette.textSecondary)
        }
    }

    private var passwordForm: some View {
        VStack(spacing: VikuSpacing.md) {
            OnboardingField(
                label: String(localized: "Username or email", bundle: .module),
                text: $viewModel.username,
                placeholder: String(localized: "your-username", bundle: .module),
                verticalPadding: VikuSpacing.md + VikuSpacing.xxs,
                usesProminentBackground: true,
                hasError: credentialFieldsHaveError,
                focus: $isUsernameFocused,
            )
            #if os(iOS)
            .textContentType(.username)
            .textInputAutocapitalization(.never)
            #endif
            .autocorrectionDisabled()

            OnboardingField(
                label: String(localized: "Password", bundle: .module),
                text: $viewModel.password,
                placeholder: String(localized: "••••••••", bundle: .module),
                isSecure: !showsPassword,
                trailingSystemImage: showsPassword ? "eye.slash" : "eye",
                trailingAction: { showsPassword.toggle() },
                verticalPadding: VikuSpacing.md + VikuSpacing.xxs,
                usesProminentBackground: true,
                hasError: credentialFieldsHaveError,
                focus: $isPasswordFocused,
            )
            #if os(iOS)
            .textContentType(.password)
            .textInputAutocapitalization(.never)
            #endif
            .autocorrectionDisabled()
        }
        .onSubmit(submitCredentials)
    }

    private var tokenForm: some View {
        VStack(spacing: VikuSpacing.md) {
            OnboardingField(
                label: String(localized: "API token", bundle: .module),
                text: $viewModel.apiToken,
                placeholder: String(localized: "vkj_...", bundle: .module),
                isSecure: !revealsToken,
                trailingSystemImage: revealsToken ? "eye.slash" : "eye",
                trailingAction: { revealsToken.toggle() },
                verticalPadding: VikuSpacing.md + VikuSpacing.xxs,
                usesProminentBackground: true,
                hasError: credentialFieldsHaveError,
                focus: $isTokenFocused,
            )
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .autocorrectionDisabled()
        }
        .onSubmit(submitCredentials)
        .onboardingAutofocus {
            guard !isBusy else { return }
            isTokenFocused = true
        }
    }

    private var submitButton: some View {
        OnboardingPrimaryButton(
            title: loading.isVisible ? Text("Signing in…", bundle: .module) : Text("Log in", bundle: .module),
            isLoading: loading.isVisible,
            action: submitCredentials,
        )
        .disabled(isBusy || !viewModel.canSave)
    }

    private var instancePageActions: some View {
        let isFinishing = viewModel.returnedFromOAuth && (loading.isVisible || didFinish)
        return VStack(spacing: VikuSpacing.xs) {
            OnboardingPrimaryButton(
                title: isFinishing
                    ? Text("Finishing up…", bundle: .module)
                    : Text("Continue in Vikunja", bundle: .module),
                isLoading: loading.isVisible || isFinishing,
            ) {
                submit(.oauth)
            }
            .disabled(isBusy || !viewModel.canSignInWithOAuth)
            .accessibilityIdentifier("onboarding.continueInVikunja")

            alternativeButton
                .disabled(isBusy)
                .padding(.bottom, VikuSpacing.sm)
        }
    }

    private var divider: some View {
        HStack(spacing: VikuSpacing.sm) {
            Rectangle().fill(palette.fieldBackground).frame(height: 1)
            Text("or", bundle: .module)
                .font(VikuFont.footnote)
                .foregroundStyle(palette.textSecondary)
            Rectangle().fill(palette.fieldBackground).frame(height: 1)
        }
        .accessibilityHidden(true)
    }

    private func providerButton(_ provider: OIDCProvider) -> some View {
        Button {
            submit(.oidc(provider))
        } label: {
            Label {
                Text("Continue with \(provider.name)", bundle: .module)
            } icon: {
                Image(systemName: "key.horizontal")
                    .accessibilityHidden(true)
            }
            .font(VikuFont.headline)
            .frame(maxWidth: .infinity)
            .padding(VikuSpacing.md)
            .foregroundStyle(palette.textPrimary)
            .background(colorScheme == .light ? VikuColor.Surface.lightInput : palette.fieldBackground, in: Capsule())
            .overlay {
                Capsule().strokeBorder(palette.onboardingIdleBorder)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.canSignInWithOIDC)
        .vikuHaptic(.light, trigger: submission) { _, new in
            new == .oidc(provider)
        }
    }

    private func advanceIfReady() {
        guard !didFinish, !isBusy else { return }
        if viewModel.savedAccount != nil {
            didFinish = true
            onSignedIn()
        } else if viewModel.awaitingTOTP, showsCredentialError, !showsToken {
            didFinish = true
            onVerificationNeeded()
        }
    }

    private func submitCredentials() {
        guard viewModel.canSave else { return }
        submit(.credentials)
    }

    private func submit(_ action: Submission) {
        guard !isBusy else { return }
        showsError = true
        showsCredentialError = action == .credentials
        // Most of the time the instance's page covers this screen right away,
        // so the button only shows progress if opening it is slow.
        loading = LoadingPresentation(revealDelay: action == .oauth ? .seconds(1) : .zero)
        loading.setLoading(true)
        submission = action
    }
}

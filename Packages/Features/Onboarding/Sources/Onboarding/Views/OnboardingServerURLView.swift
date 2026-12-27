import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuUI

struct OnboardingServerURLView: View {
    @Binding var serverAddress: String
    @Binding var usesHTTP: Bool
    let discovery: OnboardingServerDiscovery
    let onContinue: (URL, OnboardingServerDiscovery.Server) -> Void

    @Environment(\.vikuPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isURLFocused: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var loading = LoadingPresentation()
    @State private var retryCount = 0

    private struct Lookup: Equatable {
        let url: URL?
        let retryCount: Int
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VikuSpacing.lg) {
                VStack(alignment: .leading, spacing: VikuSpacing.sm) {
                    Text("Where is your Vikunja?", bundle: .module)
                        .font(VikuFont.largeTitle)
                        .fontWeight(.bold)
                        .accessibilityAddTraits(.isHeader)

                    Text("Enter your server address. We’ll look it up as you type.", bundle: .module)
                        .font(VikuFont.body)
                        .foregroundStyle(palette.textSecondary)
                }

                VStack(alignment: .leading, spacing: VikuSpacing.md) {
                    urlField
                    statusCard
                    if usesHTTP {
                        insecureConnectionWarning
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: displayedStatus)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(VikuSpacing.lg)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            OnboardingPrimaryButton(title: Text("Continue", bundle: .module), action: continueToSignIn)
                .disabled(!canContinue)
        }
        .background(palette.pageBackground)
        .foregroundStyle(palette.textPrimary)
        .onboardingAutofocus { isURLFocused = true }
        .task(id: Lookup(url: candidateURL, retryCount: retryCount)) {
            // Only an address that already failed can be retried.
            await discovery.lookUp(candidateURL, isRetry: hasFailed)
            guard !Task.isCancelled else { return }
            loading.setLoading(false)
        }
        .onChange(of: status == .searching, initial: true) { _, searching in
            if searching, !loading.isVisible {
                loading = LoadingPresentation()
            }
            loading.setLoading(searching)
        }
        .onChange(of: scenePhase) { _, phase in
            // The person may be back from turning on Wi-Fi or a VPN, or from
            // allowing local network access.
            if phase == .active {
                retry()
            }
        }
        .task(id: loading.nextUpdate) {
            guard let next = loading.nextUpdate else { return }
            do { try await ContinuousClock().sleep(until: next) } catch { return }
            guard !Task.isCancelled else { return }
            loading.advance()
        }
        .onDisappear { loading = LoadingPresentation() }
    }

    @ViewBuilder
    private var statusCard: some View {
        if let address = candidateURL, let status = displayedStatus {
            if status == .searching {
                OnboardingServerStatusCard(address: address, status: status, onRetry: retry)
                    .transition(.identity)
            } else {
                OnboardingServerStatusCard(address: address, status: status, onRetry: retry)
                    .transition(.asymmetric(
                        insertion: reduceMotion ? .opacity : .offset(y: VikuSpacing.sm).combined(with: .opacity),
                        removal: .identity,
                    ))
            }
        }
    }

    private var urlField: some View {
        HStack(spacing: VikuSpacing.sm) {
            HStack(spacing: VikuSpacing.xs) {
                protocolSelector
                addressInput
            }
            .environment(\.layoutDirection, .leftToRight)

            Color.clear
                .frame(width: VikuSpacing.lg, height: VikuSpacing.lg)
                .overlay {
                    if displayedStatus == .searching {
                        ProgressView()
                            .controlSize(.small)
                            .tint(palette.textSecondary)
                            .accessibilityLabel(Text("Looking for your server…", bundle: .module))
                            .accessibilityIdentifier("onboarding.serverLookup")
                            .transition(.identity)
                    } else if canContinue {
                        Image(systemName: "checkmark")
                            .font(VikuFont.caption2.weight(.bold))
                            .scaleEffect(0.74)
                            .dynamicTypeSize(...DynamicTypeSize.large)
                            .foregroundStyle(VikuColor.Semantic.successBadgeForeground)
                            .frame(width: VikuSpacing.lg, height: VikuSpacing.lg)
                            .background(VikuColor.Semantic.successBadge, in: Circle())
                            .transition(.asymmetric(
                                insertion: reduceMotion ? .opacity : .scale(scale: 0.55).combined(with: .opacity),
                                removal: .identity,
                            ))
                            .accessibilityHidden(true)
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.55), value: canContinue)
        }
        .font(VikuFont.body)
        .padding(VikuSpacing.md)
        .onboardingInputChrome(isFocused: isURLFocused, hasError: showsFailure)
    }

    private var addressInput: some View {
        TextField(
            text: addressBinding,
            prompt: Text("tasks.example.com", bundle: .module).foregroundColor(palette.textTertiary),
        ) {
            Text("Instance URL", bundle: .module)
        }
        .textFieldStyle(.plain)
        .accessibilityLabel(Text("Instance URL", bundle: .module))
        .accessibilityIdentifier("onboarding.serverURL")
        #if os(iOS)
        .keyboardType(.URL)
        .textContentType(.URL)
        .textInputAutocapitalization(.never)
        #endif
        .autocorrectionDisabled()
        .submitLabel(.go)
        .focused($isURLFocused)
        .tint(palette.brand)
        .onSubmit(continueToSignIn)
    }

    private var protocolSelector: some View {
        Menu {
            Toggle(isOn: Binding(get: { !usesHTTP }, set: { _ in usesHTTP = false })) {
                Text(verbatim: "https://")
                Text("Encrypted connection. Recommended.", bundle: .module)
                Image(systemName: "lock")
            }

            Toggle(isOn: Binding(get: { usesHTTP }, set: { _ in usesHTTP = true })) {
                Text(verbatim: "http://")
                Text("Unencrypted. Only for your local network.", bundle: .module)
                Image(systemName: "lock.open")
            }
        } label: {
            HStack(spacing: VikuSpacing.xs) {
                Text(verbatim: scheme)
                    .fontWeight(.medium)
                    .foregroundStyle(usesHTTP ? VikuColor.Semantic.warningText : palette.textTertiary)
                    .fixedSize()
                Image(systemName: "chevron.down")
                    .font(VikuFont.caption2.weight(.medium))
                    .scaleEffect(0.8)
                    .foregroundStyle(palette.textTertiary.opacity(0.7))
                    .accessibilityHidden(true)
            }
            .padding(.vertical, VikuSpacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Connection protocol", bundle: .module))
        .accessibilityValue(Text(verbatim: scheme))
        .accessibilityIdentifier("onboarding.serverScheme")
    }

    private var insecureConnectionWarning: some View {
        Label {
            Text(
                "Traffic to this instance won't be encrypted. Only use http on a trusted local network.",
                bundle: .module,
            )
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
        }
        .font(VikuFont.caption)
        .foregroundStyle(VikuColor.Semantic.warningText)
    }

    private var addressBinding: Binding<String> {
        Binding(
            get: { serverAddress },
            set: { newValue in
                let parsed = OnboardingServerAddress(newValue)
                serverAddress = parsed.address
                if let pastedHTTP = parsed.usesHTTP {
                    usesHTTP = pastedHTTP
                }
            },
        )
    }

    private var scheme: String {
        usesHTTP ? "http://" : "https://"
    }

    private var candidateURL: URL? {
        let address = serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, !address.contains("://") else { return nil }
        return try? InstanceURL.normalize(scheme + address, allowInsecureHTTP: usesHTTP)
    }

    private var status: OnboardingServerDiscovery.Status? {
        discovery.status(for: candidateURL)
    }

    private var displayedStatus: OnboardingServerDiscovery.Status? {
        guard let status else { return nil }
        if loading.isVisible {
            return .searching
        }
        return status == .searching ? nil : status
    }

    private var canContinue: Bool {
        if case .found = displayedStatus {
            return true
        }
        return false
    }

    private var hasFailed: Bool {
        if case .failed = status {
            return true
        }
        return false
    }

    private var showsFailure: Bool {
        if case .failed = displayedStatus {
            return true
        }
        return false
    }

    /// Looks up an address that failed again. Shows the search right away, so
    /// asking for it always has a visible effect even if it fails at once.
    private func retry() {
        guard hasFailed, !loading.isVisible else { return }
        loading = LoadingPresentation(revealDelay: .zero)
        loading.setLoading(true)
        retryCount += 1
    }

    private func continueToSignIn() {
        guard let url = candidateURL, case let .found(server) = displayedStatus else { return }
        isURLFocused = false
        onContinue(url, server)
    }
}

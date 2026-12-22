import SwiftUI
import VikuDesignSystem
import VikuUI

struct OnboardingVerificationView: View {
    let host: String
    @Bindable var viewModel: InstanceSetupViewModel
    let onVerified: () -> Void

    @Environment(\.vikuPalette) private var palette
    #if os(iOS)
    @State private var isCodeFocused = false
    #else
    @FocusState private var isCodeFocused: Bool
    #endif
    @State private var loading = LoadingPresentation(revealDelay: .zero)
    @State private var isSubmitting = false
    @State private var code = ""
    @State private var requestedDigit: Int?
    @State private var selectedDigit: Int?
    @State private var isChoosingDigit = false
    @State private var failure: VerificationFailure?

    private enum VerificationFailure: Equatable {
        case incorrectCode
        case other(String)
    }

    private let codeLength = OnboardingVerificationCode.length

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VikuSpacing.lg) {
                VStack(alignment: .leading, spacing: VikuSpacing.sm) {
                    OnboardingHostChip(host: host)
                    Text("Two-step verification", bundle: .module)
                        .font(VikuFont.largeTitle.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Enter the six-digit code from your authenticator app.", bundle: .module)
                        .font(VikuFont.body)
                        .foregroundStyle(palette.textSecondary)
                }

                VStack(alignment: .leading, spacing: VikuSpacing.sm) {
                    Text("Verification code", bundle: .module)
                        .font(VikuFont.footnote.weight(.semibold))
                        .foregroundStyle(palette.textSecondary)
                    codeInput
                    codeActions
                    switch failure {
                    case .incorrectCode:
                        OnboardingAuthErrorCard(
                            title: String(localized: "Incorrect code.", bundle: .module),
                            detail: String(localized: "Try a new code from your app.", bundle: .module),
                        )
                    case let .other(message):
                        OnboardingAuthErrorCard(title: message)
                    case nil:
                        EmptyView()
                    }
                }
            }
            .padding(VikuSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeOut(duration: 0.22), value: failure)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            OnboardingPrimaryButton(
                title: loading.isVisible ? Text("Verifying…", bundle: .module) : Text("Verify", bundle: .module),
                isLoading: loading.isVisible,
                action: submit,
            )
            .disabled(isBusy || code.count != codeLength)
        }
        .background(palette.pageBackground)
        .foregroundStyle(palette.textPrimary)
        .onboardingAutofocus {
            guard !isBusy else { return }
            isCodeFocused = true
        }
        .task(id: isSubmitting) {
            guard isSubmitting else { return }
            await viewModel.saveConnection()
            guard !Task.isCancelled else { return }

            if case let .failure(message) = viewModel.validationState {
                failure = .other(message)
            } else if viewModel.awaitingTOTP, viewModel.savedAccount == nil {
                failure = .incorrectCode
            }

            isSubmitting = false
            loading.setLoading(false)
        }
        .task(id: loading.nextUpdate) {
            guard let nextUpdate = loading.nextUpdate else { return }
            do { try await ContinuousClock().sleep(until: nextUpdate) } catch { return }
            guard !Task.isCancelled else { return }
            loading.advance()
        }
        .onChange(of: isBusy) { _, busy in
            guard !busy else { return }
            if viewModel.savedAccount != nil {
                isCodeFocused = false
                onVerified()
            } else if failure != nil {
                isCodeFocused = true
            }
        }
    }

    private var isBusy: Bool {
        isSubmitting || loading.isVisible
    }

    private var codeActions: some View {
        HStack(spacing: VikuSpacing.md) {
            PasteButton(payloadType: String.self, onPaste: pasteCode)
                .controlSize(.small)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .labelStyle(.titleAndIcon)
                .tint(palette.textSecondary)
                .accessibilityIdentifier("onboarding.pasteVerificationCode")

            Spacer()

            if !code.isEmpty {
                Button {
                    replaceCode(with: "")
                } label: {
                    Text("Clear code", bundle: .module)
                        .font(VikuFont.footnote.weight(.semibold))
                }
                .tint(palette.brand)
            }
        }
        .disabled(isBusy || viewModel.savedAccount != nil)
    }

    private func pasteCode(_ values: [String]) {
        guard !isBusy, viewModel.savedAccount == nil else { return }
        guard let pasted = values.lazy.compactMap(OnboardingVerificationCode.fromPaste).first else {
            failure = .other(String(localized: "Copy a six-digit code and try again.", bundle: .module))
            return
        }
        replaceCode(with: pasted)
    }

    private func replaceCode(with value: String) {
        code = value
        requestedDigit = nil
        selectedDigit = nil
        isChoosingDigit = false
        failure = nil
        isCodeFocused = true
    }

    private var codeInput: some View {
        let boxHeight = VikuSpacing.xxl + VikuSpacing.md
        return GeometryReader { geometry in
            editingField
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .highPriorityGesture(SpatialTapGesture().onEnded { tap in
                    focusDigit(at: tap.location.x, rowWidth: geometry.size.width)
                })
                .overlay { digitBoxes }
        }
        .frame(height: boxHeight)
        .environment(\.layoutDirection, .leftToRight)
    }

    private var editingField: some View {
        #if os(iOS)
        OnboardingCodeTextField(
            code: codeBinding,
            isFocused: $isCodeFocused,
            requestedDigit: $requestedDigit,
            selectedDigit: $selectedDigit,
            length: codeLength,
            canEdit: !isBusy,
            onSubmit: submit,
        )
        #else
        TextField(text: codeBinding, prompt: Text(verbatim: "")) {
            Text("Verification code", bundle: .module)
        }
        .labelsHidden()
        .textFieldStyle(.plain)
        .foregroundStyle(.clear)
        .tint(.clear)
        .focused($isCodeFocused)
        .disabled(isBusy)
        .accessibilityLabel(Text("Verification code", bundle: .module))
        .accessibilityIdentifier("onboarding.verificationCode")
        .onSubmit(submit)
        #endif
    }

    private var digitBoxes: some View {
        let digits = Array(code)
        let active = min(selectedDigit ?? digits.count, codeLength - 1)
        return HStack(spacing: VikuSpacing.sm) {
            ForEach(0 ..< codeLength, id: \.self) { index in
                Text(verbatim: index < digits.count ? String(digits[index]) : " ")
                    .font(VikuFont.title2.weight(.bold).monospacedDigit())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onboardingInputChrome(
                        isFocused: isCodeFocused && index == active,
                        hasError: failure != nil && !(isChoosingDigit && index == active),
                        showsOuterBorder: false,
                    )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func focusDigit(at horizontalPosition: CGFloat, rowWidth: CGFloat) {
        guard !isBusy, rowWidth > 0 else { return }
        let stride = (rowWidth + VikuSpacing.sm) / CGFloat(codeLength)
        let tappedDigit = Int((horizontalPosition + VikuSpacing.sm / 2) / stride)
        let offset = min(max(tappedDigit, 0), code.count)
        isCodeFocused = true
        isChoosingDigit = true
        selectedDigit = offset
        requestedDigit = offset
    }

    /// One editing field keeps pasted codes, keyboard deletion, and AutoFill working across the six boxes.
    private var codeBinding: Binding<String> {
        Binding(get: { code }, set: { value in
            guard !isBusy else { return }
            let updatedCode = value
                .compactMap(\.wholeNumberValue)
                .filter { (0 ... 9).contains($0) }
                .prefix(codeLength)
                .map(String.init)
                .joined()
            guard updatedCode != code else { return }
            code = updatedCode
            isChoosingDigit = false
            failure = nil
        })
    }

    private func submit() {
        guard !isBusy, code.count == codeLength else { return }
        viewModel.totpPasscode = code
        isChoosingDigit = false
        failure = nil
        loading.setLoading(true)
        isSubmitting = true
    }
}

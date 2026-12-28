import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuUI

struct OnboardingConfirmationView: View {
    @Bindable var viewModel: OnboardingConfirmationViewModel
    let animatesArrival: Bool
    let prepareApp: () async -> Bool
    let onLeave: () -> Void

    @Environment(\.vikuPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasEntered = false
    /// The counters wait for their card, so nobody misses the start.
    @State private var canCount = false
    @State private var didFinishCountAnimation = false
    @State private var isStarting = false
    @State private var isLeaving = false
    @State private var screenSize = CGSize.zero
    @State private var loading = LoadingPresentation()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VikuSpacing.xl) {
                VStack(spacing: VikuSpacing.lg) {
                    successCheck

                    VStack(spacing: VikuSpacing.sm) {
                        Text("Hello, \(viewModel.name)!", bundle: .module)
                            .font(VikuFont.largeTitle.weight(.bold))
                            .accessibilityAddTraits(.isHeader)
                            .modifier(rise(after: 0.5))

                        Text("Connected to \(viewModel.host)", bundle: .module)
                            .font(VikuFont.body)
                            .foregroundStyle(palette.textSecondary)
                            .modifier(rise(after: 0.6))
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .modifier(farewell)

                VStack(alignment: .leading, spacing: VikuSpacing.sm) {
                    OnboardingField(
                        label: String(localized: "Connection name", bundle: .module),
                        identifier: "onboarding.connectionName",
                        text: $viewModel.connectionName,
                        placeholder: String(localized: "Connection name", bundle: .module),
                        hint: String(
                            localized: "This is how it appears in Settings and when you switch connections.",
                            bundle: .module,
                        ),
                        verticalPadding: VikuSpacing.md,
                        usesProminentBackground: true,
                        hasError: viewModel.saveNameError != nil,
                    )
                    .disabled(isStarting)
                    .submitLabel(.go)
                    .onSubmit(start)
                    if let error = viewModel.saveNameError {
                        OnboardingAuthErrorCard(title: error)
                    }
                }
                .modifier(rise(after: 0.65))
                .modifier(farewell)

                statusCard
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(VikuSpacing.md)
                    .animation(.easeOut(duration: 0.15)) { $0.opacity(growsCard ? 0 : 1) }
                    .background { OnboardingGrowingSurface(isGrown: growsCard, screenSize: screenSize) }
                    .modifier(rise(after: 0.7))
            }
            .modifier(rise(after: 0, duration: 0.45))
            .padding(.horizontal, VikuSpacing.lg)
            .padding(.top, VikuSpacing.xxl)
            .padding(.bottom, VikuSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollClipDisabled()
        .scrollDisabled(isLeaving)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            OnboardingPrimaryButton(title: Text("Get started", bundle: .module), haptic: .soft, action: start)
                // Saving takes an instant, so the button keeps its look.
                .disabled(!canStart && !isStarting)
                .modifier(rise(after: 0.8))
                .modifier(farewell)
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            CGSize(
                width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom,
            )
        } action: { screenSize = $0 }
        .background {
            // The glow goes first, so it doesn't show through the grown card
            // while the whole layer fades.
            OnboardingGlowBackground()
                .animation(.easeOut(duration: 0.25)) { $0.opacity(growsCard ? 0 : 1) }
                .background { palette.pageBackground.ignoresSafeArea() }
        }
        .foregroundStyle(palette.textPrimary)
        .task(id: reduceMotion) {
            // Lets the push finish, so the entrance isn't lost in it.
            if !reduceMotion, !hasEntered {
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            }
            hasEntered = true
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            canCount = true
        }
        .task(id: isStarting) {
            guard isStarting else { return }
            let saved = await viewModel.saveConnectionName()
            guard !Task.isCancelled else { return }
            guard saved, await prepareApp() else {
                isStarting = false
                return
            }
            leave()
        }
        .onChange(of: viewModel.phase == .syncing, initial: true) { _, syncing in
            loading.setLoading(syncing)
        }
        .task(id: loading.nextUpdate) {
            guard let next = loading.nextUpdate else { return }
            do { try await ContinuousClock().sleep(until: next) } catch { return }
            guard !Task.isCancelled else { return }
            loading.advance()
        }
    }

    private var canStart: Bool {
        guard viewModel.canSaveName else { return false }
        switch displayedPhase {
        case .syncing: return false
        case .pending: return true
        case .ready: return reduceMotion || didFinishCountAnimation
        }
    }

    private func start() {
        guard canStart, !isStarting else { return }
        isStarting = true
    }

    /// The ready card becomes the first screen's background while the rest
    /// says goodbye. With Reduce Motion the whole screen fades out instead.
    private func leave() {
        if animatesArrival {
            withAnimation(OnboardingGrowingSurface.growth) {
                isLeaving = true
            }
        }
        onLeave()
    }

    private var growsCard: Bool {
        isLeaving && !reduceMotion
    }

    private var farewell: OnboardingFarewell {
        OnboardingFarewell(isLeaving: growsCard)
    }

    private func rise(after delay: TimeInterval, duration: TimeInterval = 0.5) -> OnboardingRise {
        OnboardingRise(isShown: hasEntered, delay: delay, duration: duration)
    }

    private var successCheck: some View {
        let checkDiameter = VikuSpacing.xxl * 2 - (VikuSpacing.sm + VikuSpacing.xs) * 2
        let haloDiameter = checkDiameter + VikuSpacing.xs
        return ZStack {
            if reduceMotion {
                checkHalo.frame(width: haloDiameter, height: haloDiameter)
            } else {
                checkHalo.phaseAnimator([false, true]) { halo, expanded in
                    let diameter = haloDiameter + (expanded ? VikuSpacing.xxl * 2 * 0.08 : 0)
                    halo.frame(width: diameter, height: diameter)
                        .opacity(expanded ? 0.65 : 1)
                } animation: { _ in
                    .easeInOut(duration: 1.55)
                }
            }
            Circle()
                .fill(palette.brand)
                .frame(width: checkDiameter, height: checkDiameter)
            OnboardingCheckmark(progress: hasEntered || reduceMotion ? 1 : 0)
                .fill(palette.brandForeground)
                .frame(width: checkDiameter, height: checkDiameter)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.45).delay(0.35), value: hasEntered)
        }
        .frame(width: VikuSpacing.xxl * 2, height: VikuSpacing.xxl * 2)
        .modifier(OnboardingPop(isShown: hasEntered))
        .accessibilityHidden(true)
    }

    private var checkHalo: some View {
        Circle()
            .fill(palette.brand.opacity(0.22))
    }

    private var displayedPhase: OnboardingConfirmationViewModel.Phase {
        loading.isVisible ? .syncing : viewModel.phase
    }

    @ViewBuilder
    private var statusCard: some View {
        switch displayedPhase {
        case .syncing:
            HStack(spacing: VikuSpacing.sm) {
                Text("Fetching your tasks…", bundle: .module)
                    .font(VikuFont.headline)
                Spacer(minLength: VikuSpacing.sm)
                if loading.isVisible {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityIdentifier("onboarding.syncing")

        case let .ready(summary):
            OnboardingReadySummary(counts: summary, canCount: canCount) {
                didFinishCountAnimation = true
            }

        case .pending:
            VStack(alignment: .leading, spacing: VikuSpacing.xs) {
                Text("Sync pending", bundle: .module)
                    .font(VikuFont.headline)
                Text("You can get started and retry the sync from the app.", bundle: .module)
                    .font(VikuFont.subheadline)
                    .foregroundStyle(palette.textSecondary)
            }
        }
    }
}

private struct OnboardingReadySummary: View {
    let counts: InitialSnapshotSummary
    let canCount: Bool
    let onAnimationCompleted: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress = 0.0

    var body: some View {
        OnboardingSummaryCounters(counts: counts, progress: reduceMotion ? 1 : progress)
            .task(id: canCount && !reduceMotion) {
                guard canCount, !reduceMotion else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 1.25), completionCriteria: .removed) {
                    progress = 1
                } completion: {
                    onAnimationCompleted()
                }
            }
    }
}

private struct OnboardingSummaryCounters: View, Animatable {
    let counts: InitialSnapshotSummary
    nonisolated var progress: Double

    @Environment(\.vikuPalette) private var palette

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let progress = min(max(progress, 0), 1)
        let title = Text("You're all set", bundle: .module)
            .font(VikuFont.headline)
        let projects = Int(Double(counts.projectCount) * progress)
        let tasks = Int(Double(counts.taskCount) * progress)
        let projectSummary = String(localized: "\(projects) projects", bundle: .module)
        let taskSummary = String(localized: "\(tasks) tasks", bundle: .module)
        let summary = Text("\(projectSummary), \(taskSummary)", bundle: .module)
            .font(VikuFont.subheadline.monospacedDigit())
            .foregroundStyle(palette.textSecondary)

        VStack(alignment: .leading, spacing: VikuSpacing.md) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: VikuSpacing.md) {
                    title
                    Spacer(minLength: 0)
                    summary
                        .fixedSize(horizontal: true, vertical: false)
                }

                VStack(alignment: .leading, spacing: VikuSpacing.xs) {
                    title
                    summary
                }
            }

            let barProgress = 0.65 + 0.35 * progress
            ProgressView(value: barProgress) {
                Text("Setup progress", bundle: .module)
            }
            .labelsHidden()
            .tint(progress >= 1 ? palette.semanticSuccess : palette.brand)
            .accessibilityValue(Text(barProgress, format: .percent))
            .accessibilityIdentifier("onboarding.confirmationProgress")
        }
    }
}

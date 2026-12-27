import SwiftUI
import VikuDesignSystem

struct OnboardingWelcomeView: View {
    let onConnect: () -> Void

    @Environment(\.vikuPalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible = false
    /// Plays the entrance once: coming back to this screen finds it in place.
    @State private var hasEntered = false
    @State private var hasCompletedTask = false
    @State private var tilt = OnboardingTilt()

    /// When each part starts to arrive, in seconds.
    private enum Entrance {
        static let cards = 0.15
        static let cardInterval = 0.12
        static let title = 0.55
        static let details = 0.8
        static let detailInterval = 0.08
        static let taskCompletion = 1.15
        static let button = 1.25
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VikuSpacing.lg) {
                sampleTasks

                VStack(alignment: .leading, spacing: VikuSpacing.lg) {
                    introduction
                    benefits
                }
                .padding(.horizontal, VikuSpacing.lg)
                .padding(.bottom, VikuSpacing.lg)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            OnboardingPrimaryButton(title: Text("Connect my server", bundle: .module), action: onConnect)
                .modifier(entrance(.rise, delay: Entrance.button))
        }
        .background { OnboardingGlowBackground(isLit: hasEntered) }
        .foregroundStyle(palette.textPrimary)
        .onAppear {
            isVisible = true
            hasEntered = true
        }
        .onDisappear { isVisible = false }
        .task {
            // Leaving early finishes it too, so it's done when coming back.
            try? await Task.sleep(for: .seconds(Entrance.taskCompletion))
            hasCompletedTask = true
        }
        .onChange(of: isFloating, initial: true) { _, floating in
            floating ? tilt.start() : tilt.stop()
        }
    }

    private var isFloating: Bool {
        isVisible && scenePhase == .active && !reduceMotion && !dynamicTypeSize.isAccessibilitySize
    }

    private var sampleTasks: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !isFloating)) { timeline in
            sampleTasks(at: isFloating ? timeline.date.timeIntervalSinceReferenceDate : nil)
        }
        .padding(.horizontal, VikuSpacing.xl)
        .padding(.vertical, VikuSpacing.md)
    }

    private func sampleTasks(at time: TimeInterval?) -> some View {
        VStack(spacing: VikuSpacing.sm + VikuSpacing.xs) {
            sampleTask(
                Text("Review the budget", bundle: .module),
                project: Text("Work", bundle: .module),
                date: Text("Today", bundle: .module),
                tint: .purple,
                tilt: -5,
            )
            .modifier(floating(at: time, phase: 0, depth: 0.4))
            .modifier(entrance(.drop(swing: 14), delay: Entrance.cards + Entrance.cardInterval * 0))
            .frame(maxWidth: .infinity, alignment: .leading)

            sampleTask(
                Text("Buy paint", bundle: .module),
                project: Text("Home", bundle: .module),
                date: Text("Tomorrow", bundle: .module),
                tint: .teal,
                tilt: 4,
            )
            .modifier(floating(at: time, phase: 2, depth: 1))
            .modifier(entrance(.drop(swing: -14), delay: Entrance.cards + Entrance.cardInterval * 1))
            .frame(maxWidth: .infinity, alignment: .trailing)

            sampleTask(
                Text("Call the dentist", bundle: .module),
                project: Text("Personal", bundle: .module),
                date: Text("Yesterday", bundle: .module),
                tint: .amber,
                tilt: -3,
                isCompleted: true,
            )
            .modifier(floating(at: time, phase: 4, depth: 0.7))
            .modifier(entrance(.drop(swing: 12), delay: Entrance.cards + Entrance.cardInterval * 2))
            .frame(maxWidth: .infinity)
        }
    }

    private func entrance(_ style: OnboardingEntrance.Style, delay: TimeInterval) -> OnboardingEntrance {
        OnboardingEntrance(isShown: hasEntered, style: style, delay: delay)
    }

    /// The introduction and the benefits rise one after another.
    private func detailEntrance(_ position: Int) -> OnboardingEntrance {
        entrance(.rise, delay: Entrance.details + Entrance.detailInterval * Double(position))
    }

    private func floating(at time: TimeInterval?, phase: Double, depth: Double) -> SubpixelOffset {
        guard let time else { return SubpixelOffset(offset: .zero) }
        let period = 9.0
        let position = time.truncatingRemainder(dividingBy: period) / period
        var offset = tilt.offset(depth: depth)
        offset.height += VikuSpacing.xs * 0.4 * sin(2 * .pi * position + phase)
        return SubpixelOffset(offset: offset)
    }

    private func sampleTask(
        _ title: Text,
        project: Text,
        date: Text,
        tint: VikuColor.AccentTint,
        tilt: Double,
        isCompleted: Bool = false,
    ) -> some View {
        let metadataLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: VikuSpacing.xs))
            : AnyLayout(HStackLayout(spacing: VikuSpacing.sm))

        let showsCompletion = isCompleted && (hasCompletedTask || reduceMotion)

        return HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.sm) {
            OnboardingTaskCircle(tint: tint.color, isCompleted: showsCompletion)

            VStack(alignment: .leading, spacing: VikuSpacing.xs) {
                title
                    .fontWeight(.medium)
                    .foregroundStyle(showsCompletion ? palette.textSecondary : palette.textPrimary)
                    .overlay {
                        title
                            .fontWeight(.medium)
                            .strikethrough(color: palette.textSecondary)
                            .foregroundStyle(.clear)
                            .modifier(OnboardingLeadingReveal(progress: showsCompletion ? 1 : 0))
                            .accessibilityHidden(true)
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.35).delay(0.2), value: showsCompletion)

                metadataLayout {
                    HStack(spacing: VikuSpacing.xs) {
                        Circle()
                            .fill(tint.color)
                            .frame(width: VikuSpacing.xs + VikuSpacing.xxs, height: VikuSpacing.xs + VikuSpacing.xxs)
                            .accessibilityHidden(true)
                        project
                            .fontWeight(.medium)
                    }
                    date.foregroundStyle(palette.textSecondary)
                }
                .font(VikuFont.caption)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(VikuFont.subheadline)
        .padding(.horizontal, VikuSpacing.sm + VikuSpacing.xs)
        .padding(.vertical, VikuSpacing.sm + VikuSpacing.xxs)
        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: VikuRadius.md))
        .shadow(color: tint.color.opacity(0.12), radius: VikuSpacing.sm, y: VikuSpacing.xs)
        .rotationEffect(.degrees(dynamicTypeSize.isAccessibilitySize ? 0 : tilt))
        .accessibilityElement(children: .combine)
        .accessibilityValue(isCompleted ? String(localized: "Completed", bundle: .module) : "")
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.sm) {
            OnboardingFocusingTitle(
                title: String(localized: "Welcome to Viku", bundle: .module),
                isShown: hasEntered,
                delay: Entrance.title,
            )
            .font(VikuFont.largeTitle.weight(.bold))

            Text("onboarding.welcome.introduction", bundle: .module)
                .font(VikuFont.body)
                .foregroundStyle(palette.textSecondary)
                .modifier(detailEntrance(0))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var benefits: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.md) {
            benefit(
                icon: "calendar",
                title: Text("Today and upcoming", bundle: .module),
                subtitle: Text("Your tasks sorted by date, with a calendar view", bundle: .module),
            )
            .modifier(detailEntrance(1))
            benefit(
                icon: "wifi.slash",
                title: Text("Works offline", bundle: .module),
                subtitle: Text(
                    "Create and edit tasks offline. They sync when you’re back online.",
                    bundle: .module,
                ),
            )
            .modifier(detailEntrance(2))
            benefit(
                icon: "rectangle.split.3x1",
                title: Text("List and Kanban", bundle: .module),
                subtitle: Text("The same projects and boards you already use on the web", bundle: .module),
            )
            .modifier(detailEntrance(3))
        }
    }

    private func benefit(icon: String, title: Text, subtitle: Text) -> some View {
        HStack(alignment: .top, spacing: VikuSpacing.sm + VikuSpacing.xs) {
            Image(systemName: icon)
                .font(VikuFont.body.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(palette.brand)
                .frame(width: VikuSpacing.lg + VikuSpacing.md, height: VikuSpacing.lg + VikuSpacing.md)
                .background(palette.brand.opacity(0.12), in: RoundedRectangle(cornerRadius: VikuRadius.sm))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
                title
                    .font(VikuFont.headline)
                subtitle
                    .font(VikuFont.subheadline)
                    .foregroundStyle(palette.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Moves the content without rounding to whole pixels. The cards float only a
/// few pixels per second, and `offset` alone would show each one as a jump.
private struct SubpixelOffset: ViewModifier {
    let offset: CGSize

    func body(content: Content) -> some View {
        content.visualEffect { [offset] view, _ in view.offset(offset) }
    }
}

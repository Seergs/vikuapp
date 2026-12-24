import SwiftUI
import VikuDesignSystem

/// How a part of the welcome screen arrives. With Reduce Motion everything
/// fades in together instead.
struct OnboardingEntrance: ViewModifier {
    enum Style {
        /// Fades in where it is.
        case fade(duration: TimeInterval)
        /// Drops from above and swings past its resting angle before settling.
        case drop(swing: Double)
        /// Rises while coming into focus.
        case focus
        /// Rises into place.
        case rise
    }

    let isShown: Bool
    let style: Style
    let delay: TimeInterval

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The animations are scoped to these effects, so they never pick up other
    /// changes in the content, such as the floating of the cards.
    func body(content: Content) -> some View {
        let isSettled = isShown || reduceMotion
        content
            .animation(swingAnimation) { $0.rotationEffect(.degrees(isSettled ? 0 : swing)) }
            .animation(movement) { view in
                view
                    .offset(y: isSettled ? 0 : distance)
                    .blur(radius: isSettled ? 0 : blurRadius)
            }
            .animation(fade) { $0.opacity(isShown ? 1 : 0) }
    }

    private var swing: Double {
        if case let .drop(swing) = style {
            return swing
        }
        return 0
    }

    private var distance: CGFloat {
        switch style {
        case .fade: 0
        case .drop: -VikuSpacing.xxl
        case .focus, .rise: VikuSpacing.md
        }
    }

    private var blurRadius: CGFloat {
        if case .focus = style {
            return VikuSpacing.sm
        }
        return 0
    }

    private var movement: Animation {
        switch style {
        case .drop: .spring(response: 0.5, dampingFraction: 0.72).delay(delay)
        case .fade, .focus, .rise: .spring(response: 0.45, dampingFraction: 0.85).delay(delay)
        }
    }

    /// Looser than the drop, so the extra rotation is noticeable.
    private var swingAnimation: Animation {
        .spring(response: 0.55, dampingFraction: 0.5).delay(delay)
    }

    private var fade: Animation {
        if reduceMotion {
            return .easeOut(duration: 0.3)
        }
        if case let .fade(duration) = style {
            return .easeOut(duration: duration).delay(delay)
        }
        return .easeOut(duration: 0.25).delay(delay)
    }
}

/// A title whose words come into focus one after another.
struct OnboardingFocusingTitle: View {
    let title: String
    let isShown: Bool
    let delay: TimeInterval

    var body: some View {
        FlowLayout(spacing: VikuSpacing.sm) {
            ForEach(Array(title.split(separator: " ").enumerated()), id: \.offset) { index, word in
                Text(verbatim: String(word))
                    .modifier(OnboardingEntrance(isShown: isShown, style: .focus, delay: delay + 0.07 * Double(index)))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityAddTraits([.isStaticText, .isHeader])
    }
}

/// A task circle that fills with a bounce and then draws its checkmark.
struct OnboardingTaskCircle: View {
    let tint: Color
    let isCompleted: Bool

    @Environment(\.vikuPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "circle")
            .overlay {
                Image(systemName: "circle.fill")
                    .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.5)) {
                        $0.scaleEffect(isCompleted ? 1 : 0.01).opacity(isCompleted ? 1 : 0)
                    }
            }
            .overlay {
                OnboardingCheckmark(progress: isCompleted ? 1 : 0)
                    .fill(palette.cardBackground)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.25).delay(0.15), value: isCompleted)
            }
            .foregroundStyle(tint)
            .accessibilityHidden(true)
    }
}

/// A checkmark that draws itself, sized to sit inside a circle of the same frame.
struct OnboardingCheckmark: Shape {
    nonisolated var progress: Double

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    nonisolated func path(in rect: CGRect) -> Path {
        guard progress > 0 else { return Path() }
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.30, y: rect.minY + rect.height * 0.52))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.44, y: rect.minY + rect.height * 0.66))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.70, y: rect.minY + rect.height * 0.35))
        return path
            .trimmedPath(from: 0, to: progress)
            .strokedPath(StrokeStyle(lineWidth: rect.width * 0.1, lineCap: .round, lineJoin: .round))
    }
}

/// Uncovers the content from its leading edge.
struct OnboardingLeadingReveal: ViewModifier, Animatable {
    nonisolated var progress: Double

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.mask(alignment: .leading) {
            Rectangle().scaleEffect(x: progress, anchor: .leading)
        }
    }
}

/// Fades in while moving up into place. With Reduce Motion it only fades, and
/// everything arrives together.
struct OnboardingRise: ViewModifier {
    let isShown: Bool
    let delay: TimeInterval
    let duration: TimeInterval

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(animation) { view in
            view
                .opacity(isShown ? 1 : 0)
                .offset(y: isShown || reduceMotion ? 0 : VikuSpacing.sm + VikuSpacing.xs + VikuSpacing.xxs)
        }
    }

    private var animation: Animation {
        reduceMotion
            ? .easeOut(duration: 0.3)
            : .timingCurve(0.25, 0.1, 0.25, 1, duration: duration).delay(delay)
    }
}

/// Pops in slightly past its final size. With Reduce Motion it only fades.
struct OnboardingPop: ViewModifier {
    let isShown: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Values {
        var scale = 0.6
        var opacity = 0.0
    }

    func body(content: Content) -> some View {
        if reduceMotion {
            content.modifier(OnboardingRise(isShown: isShown, delay: 0, duration: 0))
        } else {
            let bounce = UnitCurve.bezier(
                startControlPoint: UnitPoint(x: 0.3, y: 1.4), endControlPoint: UnitPoint(x: 0.5, y: 1),
            )
            content.keyframeAnimator(initialValue: Values(), trigger: isShown) { view, values in
                view
                    .scaleEffect(values.scale)
                    .opacity(values.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    LinearKeyframe(1.06, duration: 0.3, timingCurve: bounce)
                    LinearKeyframe(1, duration: 0.2, timingCurve: .easeInOut)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(1, duration: 0.3, timingCurve: .easeOut)
                }
            }
        }
    }
}

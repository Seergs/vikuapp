import SwiftUI

/// Tracks a screen's one-time cascade when the app takes over from onboarding.
///
/// It outlives `ArrivalPhase.content`, so content that loads slowly still
/// cascades in, and then finishes for good, so rows created later by scrolling
/// or filtering show up at once.
public struct VikuCascade: Equatable, Sendable {
    public enum Stage: Sendable {
        /// Content is laid out but hidden.
        case waiting
        /// Content comes in as soon as it exists.
        case running
        /// Content shows with no entrance.
        case finished
    }

    /// Time between one element and the next.
    static let step: TimeInterval = 0.07
    /// Elements past this one are below the fold and come in along with it.
    static let lastOrder = 10
    static let elementDuration: TimeInterval = 0.45

    /// How long a cascade takes from its first element to its last.
    public static let duration = Double(lastOrder) * step + elementDuration

    public private(set) var stage: Stage = .finished

    public init() {}

    public mutating func update(for phase: ArrivalPhase) {
        switch phase {
        case .waiting:
            stage = .waiting
        case .content:
            stage = .running
        case .complete where stage == .waiting:
            stage = .finished
        case .complete:
            break
        }
    }

    public mutating func finish() {
        stage = .finished
    }

    static func delay(order: Int) -> TimeInterval {
        Double(min(max(order, 0), lastOrder)) * step
    }
}

public extension View {
    /// Drops this element into place in its turn while the cascade runs.
    func vikuCascade(_ stage: VikuCascade.Stage, order: Int) -> some View {
        modifier(VikuCascadeModifier(stage: stage, order: order))
    }
}

private struct VikuCascadeModifier: ViewModifier {
    let stage: VikuCascade.Stage
    let order: Int

    @State private var hasEntered = false

    func body(content: Content) -> some View {
        let isShown = stage == .finished || (stage == .running && hasEntered)
        content
            .animation(animation) { view in
                view
                    .opacity(isShown ? 1 : 0)
                    .offset(y: isShown ? 0 : -VikuSpacing.lg)
            }
            // Through state, so an element created while the cascade runs
            // starts hidden and still enters.
            .onChange(of: stage, initial: true) { _, stage in
                hasEntered = stage != .waiting
            }
    }

    private var animation: Animation? {
        guard stage == .running else { return nil }
        return .spring(response: VikuCascade.elementDuration, dampingFraction: 0.85)
            .delay(VikuCascade.delay(order: order))
    }
}

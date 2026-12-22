import Observation

/// How far the app has got in taking over from onboarding. Outside that
/// hand-off it is always `complete`.
public enum ArrivalPhase: Sendable {
    /// Onboarding still covers the app, which holds back its content and bars.
    case waiting
    /// The screen's content comes in.
    case content
    /// Everything is in place, including the tab bar.
    case complete
}

/// Shares the arrival's progress through the environment.
///
/// An object rather than an environment value: changing a value refreshes the
/// environment of every tab in the middle of the animation, while this only
/// updates the views that read `phase`. Read it in small views for that reason.
@MainActor
@Observable
public final class AppArrival {
    public var phase = ArrivalPhase.complete

    public init() {}
}

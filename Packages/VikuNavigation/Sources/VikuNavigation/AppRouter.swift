import Observation
import SwiftUI

/// The navigation state for one `NavigationStack`. The app target creates
/// one per stack, binds `NavigationStack(path:)` to `path`, and puts it
/// in the environment; any descendant view - however deep, and across feature
/// module boundaries - reads `@Environment(AppRouter.self)` and calls `push`
/// to navigate.
///
/// This is the single cross-feature navigation mechanism (architecture audit
/// F-12). A feature that also has destinations which never leave it keeps its
/// own `Route` enum and pushes those values onto this same path via the
/// generic `push(_:)`; its own `.navigationDestination(for: Route.self)` on the
/// stack resolves them. `Router<Route>` remains available for self-contained
/// flows. Settings uses AppRouter too so it can open app-owned documentation.
@Observable
@MainActor
public final class AppRouter {
    public var path = NavigationPath()
    private let handleAppRoute: (AppRoute) -> Bool

    /// - Parameter handleAppRoute: Lets the app shell take over a route (for
    ///   example to present it above this stack). Returning `true` means the
    ///   route was handled and is not pushed; the default handles nothing.
    public init(handleAppRoute: @escaping (AppRoute) -> Bool = { _ in false }) {
        self.handleAppRoute = handleAppRoute
    }

    /// Ask the app shell to handle the route before pushing it onto this stack.
    public func push(_ route: AppRoute) {
        guard !handleAppRoute(route) else { return }
        path.append(route)
    }

    /// Navigate to a feature-local destination, resolved by that feature's own
    /// `.navigationDestination(for:)` on the same stack. For routes whose
    /// payload is a feature-private type and so can't live in `AppRoute`.
    public func push(_ route: some Hashable) {
        path.append(route)
    }

    /// Whether `route` is the destination currently on top of this stack, so
    /// callers can avoid pushing the same screen twice.
    public func isShowing(_ route: some Hashable) -> Bool {
        guard !path.isEmpty else { return false }
        var candidate = path
        candidate.removeLast()
        candidate.append(route)
        return candidate == path
    }

    public func pop() {
        guard !path.isEmpty else { return }
        path.removeLast()
    }

    public func popToRoot() {
        path = NavigationPath()
    }
}

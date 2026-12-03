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
    #if DEBUG
    private let handleAppRoute: (AppRoute) -> Bool

    public init(handleAppRoute: @escaping (AppRoute) -> Bool = { _ in false }) {
        self.handleAppRoute = handleAppRoute
    }
    #else
    public init() {}
    #endif

    /// Ask the app shell to handle the route before pushing it onto this stack.
    public func push(_ route: AppRoute) {
        #if DEBUG
        guard !handleAppRoute(route) else { return }
        #endif
        path.append(route)
    }

    /// Navigate to a feature-local destination, resolved by that feature's own
    /// `.navigationDestination(for:)` on the same stack. For routes whose
    /// payload is a feature-private type and so can't live in `AppRoute`.
    public func push(_ route: some Hashable) {
        path.append(route)
    }

    #if DEBUG
    public func isShowing(_ route: some Hashable) -> Bool {
        guard !path.isEmpty else { return false }
        var candidate = path
        candidate.removeLast()
        candidate.append(route)
        return candidate == path
    }
    #endif

    public func pop() {
        guard !path.isEmpty else { return }
        path.removeLast()
    }

    public func popToRoot() {
        path = NavigationPath()
    }
}

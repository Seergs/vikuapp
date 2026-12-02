/// Tracks which project the currently visible screen is scoped to, so a
/// globally-presented quick-add sheet can default its project to that one
/// instead of always to the account default.
///
/// Project overviews call `enterProjectScope(_:)` when they appear and
/// `exitProjectScope(_:)` when they go away. The stack lets a departing
/// overview release its scope even if another overview has already appeared.
/// `preselectedProjectID` and `preselectedProject` read the most recently
/// entered active scope. An empty stack uses the account's default project.
///
/// The stack carries the full `Project`, not just its id, because the caller
/// already has it in hand. The quick-add sheet can show it immediately while
/// it confirms the id against a freshly fetched project list
/// (see `QuickAddTaskViewModel.displayProject`).
///
/// Implemented by the app target (`QuickAddContext`) and injected the same way
/// `ToastPresenting` is.
@MainActor
public protocol QuickAddContextTracking: AnyObject {
    func enterProjectScope(_ project: Project)
    func exitProjectScope(_ project: Project)
    var preselectedProjectID: EntityID? { get }
    var preselectedProject: Project? { get }
}

import VikunjaCore

/// The app-wide set of navigation destinations that cross feature boundaries.
///
/// Any feature can push one of these onto whatever `NavigationStack` currently
/// hosts it (via `AppRouter` in the environment). The app target resolves each
/// case to a concrete screen and decides when to present it above that stack.
/// Cases carry domain values from `VikunjaCore`, keeping this enum available to
/// every feature and the app target.
///
/// This replaces the per-feature `(VikunjaTask, Project) -> AnyView` /
/// `(Project) -> AnyView` destination closures that used to be threaded through
/// five feature initializers, plus the `...DestinationBox` wrappers that worked
/// around `AnyView` erasing navigation identity (architecture audit F-12).
/// Intra-feature destinations that carry feature-private payload (e.g. a
/// `ProjectNode` tree) still travel through a feature-local `Route` enum on the
/// same stack — see `Router`.
public enum AppRoute: Hashable, Sendable {
    /// Sets up a new connection starting with the server address.
    case addConnection
    /// Opens the details of an existing connection.
    case editConnection(InstanceAccount)
    /// The index of bundled guides, available without connectivity.
    case documentationIndex
    /// Bundled documentation, identified independently of language and title.
    case documentationArticle(String)
    /// A single task's detail screen. Carries the owning `Project` alongside
    /// the task (not just its id) so the detail screen's pill/swatch never
    /// needs a second fetch.
    case taskDetail(VikunjaTask, Project)
    /// A single project's overview, reached from outside the Projects tree
    /// (a task's project pill, today). Seeded from a bare `Project`, so its
    /// "Subprojects" section doesn't render — matching the old
    /// `ProjectOverviewRootView` cross-feature entry point.
    case projectOverview(Project)
    /// The field-by-field resolution of a conflicted task edit, identified by
    /// its queued operation. Presented above the current screen.
    case taskConflict(operationID: Int64)
    /// The resolution of a conflicted comment edit, identified by its queued
    /// operation. Presented above the current screen.
    case commentConflict(operationID: Int64)
    /// Quick Add for a new task that will be linked to an existing one.
    /// Presented above the current screen.
    case createRelatedTask(RelatedTaskDraft)
}

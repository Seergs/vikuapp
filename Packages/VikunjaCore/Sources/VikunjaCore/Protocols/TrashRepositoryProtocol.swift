/// The server's trash. Only meaningful when `CapabilityProvider` supports
/// `.trash`; older servers delete for good.
public protocol TrashRepositoryProtocol: Sendable {
    func fetchTrashedTasks() async throws -> [TrashedTask]
    func fetchTrashedProjects() async throws -> [TrashedProject]

    /// Succeeds when the task is already out of the trash. Throws `.notFound`
    /// when the server doesn't have it.
    func restoreTask(id: EntityID) async throws

    /// Also restores the sub-projects deleted with it. Throws `.notFound` when
    /// the project isn't in the trash, whether it's live or gone.
    func restoreProject(id: EntityID) async throws
}

/// The server's trash. Only meaningful when `CapabilityProvider` supports
/// `.trash`; older servers delete for good.
public protocol TrashRepositoryProtocol: Sendable {
    func fetchTrashedTasks() async throws -> [TrashedTask]
    func fetchTrashedProjects() async throws -> [TrashedProject]
}

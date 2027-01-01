/// Reads the tasks that descriptions and comments link to.
public protocol LinkedTaskRepositoryProtocol: Sendable {
    /// The tasks available on this device, by server id. An id without an
    /// entry is deleted, out of this account's reach, or not synced yet.
    func linkedTasks(ids: Set<Int>) async throws -> [Int: LinkedTask]
}

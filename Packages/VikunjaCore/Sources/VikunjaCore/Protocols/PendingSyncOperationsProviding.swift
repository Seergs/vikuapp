import Foundation

/// Streams one account's queued mutations for the Settings "Pending Sync"
/// screen. The stream emits an initial snapshot and then again whenever the
/// queue or a target row changes, so the screen follows a drain without
/// polling.
public protocol PendingSyncOperationsProviding: Sendable {
    func observePendingSyncOperations(
        accountID: UUID,
    ) async -> AsyncThrowingStream<[PendingSyncOperation], Error>

    #if DEBUG
    /// Developer recovery tool: drops only queue entries for this account.
    /// Leaves cached entities untouched and does not cancel requests already in flight.
    func clearPendingSyncQueue(accountID: UUID) async throws
    #endif

    /// Removes `id` from the account's queue only when it's a conflict.
    /// Conflicted items are never drained, so this drops the abandoned local
    /// attempt without writing to the server. Implementations may restore cached
    /// placement from server metadata retained with that conflict. A conflict normally
    /// triggers a server pull, but a failed pull can leave the local row
    /// stale until the next successful sync.
    func discardConflictedPendingSyncOperation(id: Int64, accountID: UUID) async throws

    /// The field-by-field detail of conflicted task edit `id`. Built on
    /// demand so the operation list stays cheap. `nil` when `id` isn't a
    /// conflicted task edit of this account, or is a legacy edit queued
    /// without the field snapshot a comparison needs.
    func taskConflict(operationID id: Int64, accountID: UUID) async throws -> TaskConflict?
}

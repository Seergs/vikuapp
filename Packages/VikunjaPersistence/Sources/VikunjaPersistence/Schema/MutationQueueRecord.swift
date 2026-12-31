import Foundation
import GRDB

/// Which local table a queued mutation targets. Grows by one case per
/// entity as later slices add their own offline support (Label, VikunjaTask,
/// ...) - the `mutationQueueItem` table itself needs no schema change.
enum MutationEntityType: String, Codable, Sendable {
    case quickAddSettings
    case project
    case filter
    case label
    case task
    /// A comment on a task. Uses the shared `create`/`update`/`delete`
    /// operations, with the comment's own local id as `targetLocalID` and
    /// its task carried in the payload — unlike labels/relations, which are
    /// queued against the `.task` row itself.
    case comment
}

/// What a queued mutation does to its target. `create`/`update`/`delete`
/// cover whole-object writes; a sub-resource op (e.g. labels-on-task) can
/// add its own case later without a schema change. `addLabel`/`removeLabel`
/// are resolved via `TaskLabelMutationPayload`; `addRelation`/`removeRelation`
/// via `TaskRelationMutationPayload`. Both pairs are queued against a `.task`
/// item.
enum MutationOperation: String, Codable, Sendable {
    case moveBucket
    case setTaskPosition
    /// One task in a bulk completion request, grouped by TaskCompletionPayload.batchID.
    case setCompletion
    /// One task in a bulk due-date request, grouped by TaskDueDatePayload.batchID.
    case setDueDate
    case create
    case update
    case delete
    /// Takes a task or project back out of the server's trash.
    case restore
    case addLabel
    case removeLabel
    case addRelation
    case removeRelation
}

enum MutationStatus: String, Codable, Sendable {
    case pending
    case inFlight
    case failed
}

/// Row shape of the `mutationQueueItem` table: one pending write to replay
/// against the server once reachable, entity-agnostic by design (see
/// `DatabaseMigrations`). `payload` is the JSON-encoded full target state for
/// `create`/`update` (the API is full-object-replace, not a partial diff);
/// for `delete` it carries whatever the server needs to address the row
/// (its `remoteID`), since the local row may already be gone by drain time.
struct MutationQueueRecord: Codable, Equatable, Sendable {
    var id: Int64?
    var accountID: UUID
    var entityType: MutationEntityType
    var operation: MutationOperation
    var targetLocalID: UUID
    var payload: String?
    var createdAt: Date
    var retryCount: Int
    var lastError: String?
    var status: MutationStatus
    /// Set when a queued `update` conflicts with a newer server-side edit
    /// observed by the most recent pull — draining skips it until a person
    /// resolves it, which isn't built yet.
    var needsConflictResolution: Bool
    /// Snapshot of the row's `serverUpdatedAt` at the moment this mutation
    /// was enqueued. Belongs to the mutation (not the mutable row) so pulls
    /// that refresh a protected row cannot invalidate the conflict baseline.
    var baseUpdatedAt: Date?
    /// Structured diagnostic JSON; lastError retains legacy text and Kanban recovery codes.
    var failureDetails: String?
    var taskUnavailable: Bool?
}

extension MutationQueueRecord: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "mutationQueueItem"

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

extension MutationQueueRecord {
    var isBlockedByConflict: Bool {
        guard needsConflictResolution else { return false }
        // Kanban also uses the flag to pause writes after rejection or an unconfirmed response.
        if lastError.flatMap(KanbanCreationFailure.init(rawValue:)) != nil {
            return false
        }
        if let moveFailure = lastError.flatMap(KanbanMoveFailure.init(rawValue:)) {
            return moveFailure == .conflict
        }
        return true
    }

    var canDiscardConflict: Bool {
        needsConflictResolution && taskUnavailable != true
            && lastError.flatMap(KanbanCreationFailure.init(rawValue:)) == nil
            && lastError.flatMap(KanbanMoveFailure.init(rawValue:)) == nil
    }

    mutating func recordFailure(_ error: any Error) {
        lastError = String(describing: error)
        failureDetails = StoredSyncFailure(error: error).encoded
    }
}

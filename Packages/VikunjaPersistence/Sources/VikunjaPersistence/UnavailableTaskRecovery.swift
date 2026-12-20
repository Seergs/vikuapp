import Foundation
import GRDB
import VikunjaCore

/// Retains the original queued values separately from the task cache. A single
/// recovery entry survives cache deletion and cannot be replayed by the drain.
struct UnavailableTaskRecovery: Codable {
    let title: String?
    let items: [MutationQueueRecord]

    private struct CommentTarget: Decodable {
        let taskLocalID: UUID
    }

    static func pendingItems(accountID: UUID, db: Database) throws -> [UUID: [MutationQueueRecord]] {
        let items = try MutationQueueRecord.filter(Column("accountID") == accountID)
            .order(Column("id")).fetchAll(db)
        var byTask: [UUID: [MutationQueueRecord]] = [:]
        for item in items where item.taskUnavailable != true {
            switch item.entityType {
            case .task:
                byTask[item.targetLocalID, default: []].append(item)
            case .comment:
                if let target = try? KanbanLocalMutations.decode(CommentTarget.self, item: item) {
                    byTask[target.taskLocalID, default: []].append(item)
                }
            default:
                break
            }
        }
        return byTask
    }

    static func retain(
        _ items: [MutationQueueRecord], taskLocalID: UUID, title: String?, db: Database,
    ) throws {
        guard var entry = items.first else { return }
        let edit = items.last { $0.entityType == .task && [.create, .update].contains($0.operation) }
        let editedTitle = edit.flatMap { item in
            try? KanbanLocalMutations.decode(TaskCreateOrUpdatePayload.self, item: item).title
        }
        let recovery = Self(title: editedTitle ?? title, items: items)
        for item in items.dropFirst() {
            try item.delete(db)
        }
        entry.entityType = .task
        entry.operation = .update
        entry.targetLocalID = taskLocalID
        entry.payload = try KanbanLocalMutations.encode(recovery)
        entry.status = .failed
        entry.taskUnavailable = true
        entry.needsConflictResolution = true
        entry.lastError = nil
        entry.failureDetails = nil
        try entry.update(db)
    }

    static func checkConflictTarget(operationID: Int64, accountID: UUID, db: Database) throws {
        let rows = try MutationQueueRecord.filter(Column("accountID") == accountID)
            .filter(Column("taskUnavailable") == true).fetchAll(db)
        for row in rows {
            let recovery = try KanbanLocalMutations.decode(Self.self, item: row)
            if recovery.items.contains(where: { $0.id == operationID }) {
                throw TaskConflictTargetUnavailable()
            }
        }
    }

    var changes: [UnavailableTaskChange] {
        items.flatMap(Self.changes)
    }

    private static func changes(for item: MutationQueueRecord) -> [UnavailableTaskChange] {
        if item.entityType == .comment, item.operation != .delete,
           let comment = try? KanbanLocalMutations.decode(TaskCommentCreatePayload.self, item: item) {
            return [.comment(comment.text)]
        }
        if item.operation.isBulkTaskChange, let intent = try? TaskBulkIntent(item: item) {
            switch intent.change {
            case let .completion(isDone): return [.completion(isDone)]
            case let .dueDate(date): return [.dueDate(date)]
            }
        }
        guard item.entityType == .task, [.create, .update].contains(item.operation),
              let edit = try? KanbanLocalMutations.decode(TaskCreateOrUpdatePayload.self, item: item)
        else { return [.other(item.operation.pendingSyncAction)] }

        let base = edit.baseFields
        var changes: [UnavailableTaskChange] = []
        if base?.title != edit.title {
            changes.append(.title(edit.title))
        }
        if base?.description != (edit.description ?? "") {
            changes.append(.description(edit.description ?? ""))
        }
        if let base {
            if base.isDone != edit.isDone {
                changes.append(.completion(edit.isDone))
            }
            if base.dueDate != edit.dueDate {
                changes.append(.dueDate(edit.dueDate))
            }
            if base.priority != edit.priority || base.projectLocalID != edit.projectLocalID
                || base.reminders != TaskEditableFields(edit).reminders {
                changes.append(.other(.update))
            }
        }
        return changes.isEmpty ? [.other(.update)] : changes
    }
}

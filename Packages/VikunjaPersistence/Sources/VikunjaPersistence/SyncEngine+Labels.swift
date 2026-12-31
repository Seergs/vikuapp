import Foundation
import GRDB
import VikunjaCore

extension SyncEngine {
    // MARK: - Pulling labels

    /// Fetches every label from the server and reconciles it into the local
    /// store — same shape as `pullProjects()`, minus the parent-link pass:
    /// labels have no hierarchy, so nothing depends on draining in a
    /// particular order the way a sub-project does.
    public func pullLabels() async throws {
        let pulled = try await labelRepository.fetchLabels()
        let now = Date()

        try await localStore.write { db in
            let deletedIDs = try Self.pendingDeleteRemoteIDs(accountID: self.accountID, entityType: .label, db: db)
            let remoteLabels = pulled.filter { !deletedIDs.contains($0.id.remoteValue ?? 0) }
            let localRows = try LabelRecord.fetchAll(db).filter { $0.accountID == self.accountID }
            let localIDByRemoteID = Self.reserveLabelLocalIDs(for: remoteLabels, existing: localRows)
            let queuedTargetLocalIDs = try Self.queuedTargetLocalIDs(
                accountID: self.accountID, entityType: .label, db: db,
            )

            try Self.upsertLabelRows(
                for: remoteLabels, accountID: self.accountID, localIDByRemoteID: localIDByRemoteID,
                protectedLocalIDs: queuedTargetLocalIDs, db: db,
            )
            try Self.deleteMissingLabelRows(
                localRows,
                stillPresentRemoteIDs: Set(remoteLabels.compactMap(\.id.remoteValue)),
                protectedLocalIDs: queuedTargetLocalIDs,
                db: db,
            )

            try SyncStateRecord(accountID: self.accountID, entityType: .label, lastPulledAt: now).save(db)
        }
    }

    private static func reserveLabelLocalIDs(
        for remoteLabels: [Label],
        existing localRows: [LabelRecord],
    ) -> [Int: UUID] {
        var localIDByRemoteID: [Int: UUID] = Dictionary(
            uniqueKeysWithValues: localRows.compactMap { row in row.remoteID.map { ($0, row.localID) } },
        )
        for label in remoteLabels {
            guard let remoteID = label.id.remoteValue, localIDByRemoteID[remoteID] == nil else { continue }
            localIDByRemoteID[remoteID] = UUID()
        }
        return localIDByRemoteID
    }

    /// Same `protectedLocalIDs` skip as `upsertRows` - see its doc comment.
    /// Unlike projects, a label never refreshes anything on a protected row:
    /// there's no `serverUpdatedAt` to keep current, and `drainLabelUpdate`
    /// merges against the server's label itself.
    private static func upsertLabelRows(
        for remoteLabels: [Label],
        accountID: UUID,
        localIDByRemoteID: [Int: UUID],
        protectedLocalIDs: Set<UUID>,
        db: Database,
    ) throws {
        for label in remoteLabels {
            guard let remoteID = label.id.remoteValue, let localID = localIDByRemoteID[remoteID] else { continue }
            guard !protectedLocalIDs.contains(localID) else { continue }
            let row = LabelRecord(
                localID: localID,
                accountID: accountID,
                remoteID: remoteID,
                title: label.title,
                hexColor: label.hexColor,
            )
            try row.save(db)
        }
    }

    private static func deleteMissingLabelRows(
        _ localRows: [LabelRecord],
        stillPresentRemoteIDs: Set<Int>,
        protectedLocalIDs: Set<UUID>,
        db: Database,
    ) throws {
        for row in localRows {
            guard let remoteID = row.remoteID, !stillPresentRemoteIDs.contains(remoteID) else { continue }
            guard !protectedLocalIDs.contains(row.localID) else { continue }
            try row.delete(db)
        }
    }

    // MARK: - Draining label mutations

    /// Same shape as `drainProjectMutations()`, minus the conflict re-pull:
    /// a label mutation never gets flagged `.conflicted` in the first place,
    /// so there's nothing here that would ever need one.
    public func drainLabelMutations() async throws {
        let items = try await localStore.read { db in
            try MutationQueueRecord.fetchAll(db)
                .filter {
                    $0.accountID == self.accountID && $0.entityType == .label
                        && ($0.status == .pending || $0.status == .failed) && !$0.needsConflictResolution
                }
                .sorted { $0.createdAt < $1.createdAt }
        }
        var serverLabels: [Label]?
        for item in items {
            try Task.checkCancellation()
            try await drainLabel(item, serverLabels: &serverLabels)
        }
    }

    /// `serverLabels` is loaded by the first update that needs it and shared
    /// by the rest of the drain.
    private func drainLabel(_ item: MutationQueueRecord, serverLabels: inout [Label]?) async throws {
        do {
            switch item.operation {
            case .create: try await drainLabelCreate(item)
            case .update: try await drainLabelUpdate(item, serverLabels: &serverLabels)
            case .delete: try await drainLabelDelete(item)
            case .restore, .addLabel, .removeLabel, .addRelation, .removeRelation, .moveBucket, .setTaskPosition,
                 .setCompletion, .setDueDate:
                // Only ever queued against `entityType: .task` - unreachable
                // here since `drainLabelMutations()` filters to `.label`.
                break
            }
        } catch {
            try await markFailed(item, error: error)
        }
    }

    private func drainLabelCreate(_ item: MutationQueueRecord) async throws {
        guard let payload: LabelCreateOrUpdatePayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        let fields = LabelEditableFields(payload)
        let created = try await labelRepository.create(fields.label(id: .local(item.targetLocalID)))
        try await applyLabelPushResult(created, sent: fields, completing: item)
    }

    /// Applies only the fields the person changed on top of the server's
    /// current label, because the update endpoint replaces the whole object.
    /// Reads it from the label list, which needs no permission beyond the one
    /// a pull already uses.
    private func drainLabelUpdate(_ item: MutationQueueRecord, serverLabels: inout [Label]?) async throws {
        guard let payload: LabelCreateOrUpdatePayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        let currentRow = try await localStore.read { db in try LabelRecord.fetchOne(db, key: item.targetLocalID) }
        guard let currentRow, let remoteID = currentRow.remoteID else {
            return // Not synced yet — there's nothing server-side to update.
        }
        let labels: [Label] = if let serverLabels {
            serverLabels
        } else {
            try await labelRepository.fetchLabels()
        }
        serverLabels = labels
        guard let server = labels.first(where: { $0.id == .remote(remoteID) }) else {
            throw VikunjaError.notFound
        }
        let edited = LabelEditableFields(payload)
        let serverFields = LabelEditableFields(server)
        let merged = payload.baseFields.map { serverFields.applyingChanges(from: $0, to: edited) } ?? edited
        guard merged != serverFields else {
            // The server already holds this result, so there's nothing to upload.
            try await applyLabelPushResult(server, sent: edited, completing: item)
            return
        }
        // Editing the server's own label keeps its description.
        var label = server
        label.title = merged.title
        label.hexColor = merged.hexColor
        let updated = try await labelRepository.update(label)
        try await applyLabelPushResult(updated, sent: edited, completing: item)
    }

    private func drainLabelDelete(_ item: MutationQueueRecord) async throws {
        guard let payload: LabelDeletePayload = try decodePayload(item.payload) else {
            throw DrainError.invalidPayload
        }
        try await labelRepository.delete(id: .remote(payload.remoteID))
        try await localStore.write { db in
            if let row = try LabelRecord.fetchOne(db, key: item.targetLocalID) {
                try row.delete(db)
            }
            try item.delete(db)
        }
    }

    /// `sent` is the local state the upload started from and `label` what the
    /// server now holds. A field edited again during the request differs from
    /// `sent` and keeps its newer local value.
    private func applyLabelPushResult(
        _ label: Label, sent: LabelEditableFields, completing item: MutationQueueRecord,
    ) async throws {
        guard let remoteID = label.id.remoteValue else {
            preconditionFailure("SyncEngine: a pushed label create/update's response must carry a resolved remote id")
        }
        let confirmed = LabelEditableFields(label)
        try await localStore.write { db in
            if var row = try LabelRecord.fetchOne(db, key: item.targetLocalID) {
                row.remoteID = remoteID
                row.apply(confirmed.applyingChanges(from: sent, to: LabelEditableFields(row)))
                try row.save(db)
            } else if item.operation == .create {
                try Self.enqueueCompensatingDelete(item, remoteID: remoteID, db: db)
            }
            try Self.completePush(item, updatedAt: nil, labelFields: confirmed, db: db)
        }
    }
}

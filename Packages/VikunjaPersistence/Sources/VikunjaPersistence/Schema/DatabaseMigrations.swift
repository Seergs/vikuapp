import GRDB

/// Registers every schema migration for the local offline store, in the
/// order they must run. `LocalStore` applies this migrator to its
/// `DatabasePool` on startup; GRDB tracks which migrations already ran
/// per-database, so this is idempotent.
///
/// Append-only: once a migration has shipped, never edit it, add a new one
/// instead. Later entities (Label, VikunjaTask, ...) each land as their own
/// additive migration here, not by editing `createProject`/
/// `createMutationQueue`.
enum DatabaseMigrations {
    static func registerAll(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("createProject", migrate: createProject)
        migrator.registerMigration("createMutationQueue", migrate: createMutationQueue)
        migrator.registerMigration("createSyncState", migrate: createSyncState)
        migrator.registerMigration("createLabel", migrate: createLabel)
        migrator.registerMigration("createTask", migrate: createTask)
        migrator.registerMigration("createTaskRelation", migrate: createTaskRelation)
        migrator.registerMigration("createTaskComment", migrate: createTaskComment)
        migrator.registerMigration("createTaskReminder", migrate: createTaskReminder)
        migrator.registerMigration("addBaseUpdatedAtToMutationQueue", migrate: addBaseUpdatedAtToMutationQueue)
        migrator.registerMigration("createSavedFilter", migrate: createSavedFilter)
        migrator.registerMigration("createVirtualProjectTask", migrate: createVirtualProjectTask)
        migrator.registerMigration("createKanban", migrate: createKanban)
        migrator.registerMigration("addSyncFailureDetails") { db in
            try db.alter(table: "mutationQueueItem") { table in
                table.add(column: "failureDetails", .text)
            }
        }
        migrator.registerMigration("createTaskCommentSync") { db in
            try db.create(table: "taskCommentSync") { table in
                table.column("accountID", .text).notNull().indexed()
                table.column("taskLocalID", .text).notNull()
                    .references("task", column: "localID", onDelete: .cascade)
                table.column("lastSuccessfulDownloadAt", .datetime).notNull()
                table.primaryKey(["accountID", "taskLocalID"])
            }
        }
        migrator.registerMigration("indexIncomingTaskRelations") { db in
            try db.create(
                index: "taskRelation_on_accountID_otherTaskRemoteID",
                on: "taskRelation",
                columns: ["accountID", "otherTaskRemoteID"],
            )
        }
        migrator.registerMigration("createQuickAddSettings") { db in
            try db.create(table: "quickAddSettings") { table in
                table.primaryKey("accountID", .text)
                table.column("mode", .text).notNull()
                table.column("revision", .text).notNull()
            }
        }
        migrator.registerMigration("createTaskAttachmentMetadata", migrate: createTaskAttachmentMetadata)
        migrator.registerMigration("createSyncOwnership") { db in
            try db.create(table: "syncOwnership") { table in
                table.primaryKey("accountID", .text)
                table.column("token", .text).notNull()
                table.column("processID", .integer).notNull()
                table.column("processStartedAt", .text)
            }
        }
        migrator.registerMigration("createKanbanViewCatalog", migrate: createKanbanViewCatalog)
        migrator.registerMigration("addProjectPendingOnlineCreationAt") { db in
            try db.alter(table: "project") { table in
                table.add(column: "pendingOnlineCreationAt", .datetime)
            }
        }
        migrator.registerMigration("addAutomaticKanbanMembership", migrate: addAutomaticKanbanMembership)
        migrator.registerMigration("addUnavailableTaskRecovery", migrate: addUnavailableTaskRecovery)
        migrator.registerMigration("createTaskDescriptionDraft", migrate: createTaskDescriptionDraft)
        migrator.registerMigration("addTaskIdentifier", migrate: addTaskIdentifier)
    }

    private static func addTaskIdentifier(_ db: Database) throws {
        try db.alter(table: "task") { table in
            table.add(column: "identifier", .text)
        }
    }

    private static func createTaskDescriptionDraft(_ db: Database) throws {
        try db.create(table: "taskDescriptionDraft") { table in
            table.primaryKey("taskLocalID", .text).references("task", column: "localID", onDelete: .cascade)
            table.column("accountID", .text).notNull().indexed()
            table.column("revision", .text).notNull()
            table.column("originalHTML", .text)
            table.column("html", .text)
            table.column("updatedAt", .datetime).notNull()
        }
    }

    private static func addAutomaticKanbanMembership(_ db: Database) throws {
        try db.alter(table: "kanbanView") { table in
            table.add(column: "automaticMembership", .text)
            table.add(column: "needsMembershipRefresh", .boolean).notNull().defaults(to: false)
        }
    }

    private static func addUnavailableTaskRecovery(_ db: Database) throws {
        try db.alter(table: "mutationQueueItem") { table in
            table.add(column: "taskUnavailable", .boolean)
        }
    }

    private static func createKanbanViewCatalog(_ db: Database) throws {
        try db.create(table: "kanbanViewCatalog") { table in
            table.column("projectLocalID", .text).notNull()
            table.column("accountID", .text).notNull()
            table.column("views", .text).notNull()
            table.primaryKey(["projectLocalID"])
            table.foreignKey(
                ["projectLocalID", "accountID"],
                references: "project",
                columns: ["localID", "accountID"],
                onDelete: .cascade,
            )
        }
    }

    private static func createTaskAttachmentMetadata(_ db: Database) throws {
        try db.create(table: "taskAttachmentCatalog") { table in
            table.column("accountID", .text).notNull().indexed()
            table.column("taskLocalID", .text).notNull()
                .references("task", column: "localID", onDelete: .cascade)
            table.column("revision", .text).notNull()
            table.column("lastSuccessfulDownloadAt", .datetime)
            table.primaryKey(["accountID", "taskLocalID"])
        }
        try db.create(table: "taskAttachment") { table in
            table.column("accountID", .text).notNull().indexed()
            table.column("taskLocalID", .text).notNull()
                .references("task", column: "localID", onDelete: .cascade)
            table.column("remoteID", .integer).notNull()
            table.column("position", .integer).notNull()
            table.column("fileName", .text).notNull()
            table.column("mimeType", .text).notNull()
            table.column("sizeBytes", .integer).notNull()
            table.column("created", .datetime).notNull()
            table.column("authorID", .integer).notNull()
            table.column("authorUsername", .text).notNull()
            table.column("authorName", .text)
            table.column("authorEmail", .text)
            table.primaryKey(["accountID", "taskLocalID", "remoteID"])
        }
    }

    private static func createProject(_ db: Database) throws {
        try db.create(table: "project") { table in
            table.primaryKey("localID", .text)
            // Every table here is keyed by `accountID` (`InstanceAccount.
            // id`) rather than living in its own per-account database file,
            // so a single `SyncCoordinator` can iterate every saved account
            // against one `LocalStore`. A project's `remoteID` is therefore
            // only unique within its own account, not across the table.
            table.column("accountID", .text).notNull().indexed()
            table.column("remoteID", .integer)
            table.column("title", .text).notNull()
            table.column("description", .text)
            table.column("isArchived", .boolean).notNull().defaults(to: false)
            table.column("isFavorite", .boolean).notNull().defaults(to: false)
            table.column("parentProjectLocalID", .text)
                .indexed()
                .references("project", column: "localID", onDelete: .setNull)
            table.column("position", .double).notNull().defaults(to: 0)
            table.column("hexColor", .text).notNull().defaults(to: "")
            // Vikunja's server `updated` timestamp as of the last successful
            // pull or push; nil until the networking layer decodes it
            // (today's `ProjectDTO` doesn't yet). Compared against on push
            // to detect a server-side edit the queued mutation wasn't
            // based on.
            table.column("serverUpdatedAt", .datetime)
        }
        try db.create(
            index: "project_on_accountID_remoteID",
            on: "project",
            columns: ["accountID", "remoteID"],
            unique: true,
        )
    }

    private static func createMutationQueue(_ db: Database) throws {
        try db.create(table: "mutationQueueItem") { table in
            table.autoIncrementedPrimaryKey("id")
            table.column("accountID", .text).notNull()
            table.column("entityType", .text).notNull()
            table.column("operation", .text).notNull()
            table.column("targetLocalID", .text).notNull().indexed()
            table.column("payload", .text)
            table.column("createdAt", .datetime).notNull()
            table.column("retryCount", .integer).notNull().defaults(to: 0)
            table.column("lastError", .text)
            table.column("status", .text).notNull().defaults(to: "pending")
                .check { ["pending", "inFlight", "failed"].contains($0) }
            // Set when a queued update conflicts with a newer server-side
            // edit the most recent pull observed. A conflicted row keeps
            // `status == "pending"` — it isn't a push failure, it's blocked
            // on a person choosing "keep mine" or "keep server" (not built
            // yet) — and the drain query excludes it by this flag instead.
            table.column("needsConflictResolution", .boolean).notNull().defaults(to: false)
        }
        // Queue drain scans one account's pending rows in FIFO order.
        try db.create(
            index: "mutationQueueItem_on_accountID_status_createdAt",
            on: "mutationQueueItem",
            columns: ["accountID", "status", "createdAt"],
        )
    }

    private static func createSyncState(_ db: Database) throws {
        // One row per account per entity type ("project", later "label"/
        // "task"/...), reusing the same free-text discriminator
        // `mutationQueueItem.entityType` already uses, so this table never
        // needs its own migration when a later slice adds an entity.
        try db.create(table: "syncState") { table in
            table.column("accountID", .text).notNull()
            table.column("entityType", .text).notNull()
            table.column("lastPulledAt", .datetime).notNull()
            table.primaryKey(["accountID", "entityType"])
        }
    }

    private static func createLabel(_ db: Database) throws {
        try db.create(table: "label") { table in
            table.primaryKey("localID", .text)
            // Same per-account scoping as `project` - see its own comment.
            table.column("accountID", .text).notNull().indexed()
            table.column("remoteID", .integer)
            table.column("title", .text).notNull()
            table.column("hexColor", .text).notNull().defaults(to: "")
        }
        try db.create(
            index: "label_on_accountID_remoteID",
            on: "label",
            columns: ["accountID", "remoteID"],
            unique: true,
        )
    }

    private static func createTask(_ db: Database) throws {
        try db.create(table: "task") { table in
            table.primaryKey("localID", .text)
            // Same per-account scoping as `project`/`label` - see `createProject`'s comment.
            table.column("accountID", .text).notNull().indexed()
            table.column("remoteID", .integer)
            table.column("title", .text).notNull()
            table.column("description", .text)
            table.column("isDone", .boolean).notNull().defaults(to: false)
            table.column("dueDate", .datetime)
            table.column("priority", .integer).notNull().defaults(to: 0)
            table.column("projectLocalID", .text)
                .notNull()
                .indexed()
                .references("project", column: "localID", onDelete: .cascade)
            // Vikunja's server `updated` timestamp as of the last successful
            // pull or push — same role as `createProject`'s own
            // `serverUpdatedAt` column, backing the task mutation queue's
            // conflict detection (`SyncEngine.drainTaskMutations`).
            table.column("serverUpdatedAt", .datetime)
            // Denormalized cache of this task's label remote ids, comma-
            // joined - backs `OfflineTaskRepository`'s best-effort label
            // display (see `TaskRecord.labelRemoteIDs`'s own doc comment).
            table.column("labelRemoteIDs", .text).notNull().defaults(to: "")
        }
        try db.create(
            index: "task_on_accountID_remoteID",
            on: "task",
            columns: ["accountID", "remoteID"],
            unique: true,
        )
    }

    private static func createTaskComment(_ db: Database) throws {
        try db.create(table: "taskComment") { table in
            table.primaryKey("localID", .text)
            // Same per-account scoping as every table above.
            table.column("accountID", .text).notNull().indexed()
            table.column("remoteID", .integer)
            table.column("taskLocalID", .text)
                .notNull()
                .indexed()
                .references("task", column: "localID", onDelete: .cascade)
            table.column("comment", .text).notNull()
            table.column("authorID", .integer).notNull()
            table.column("authorUsername", .text).notNull()
            table.column("authorName", .text)
            table.column("authorEmail", .text)
            table.column("created", .datetime).notNull()
            table.column("updated", .datetime).notNull()
        }
        try db.create(
            index: "taskComment_on_accountID_remoteID",
            on: "taskComment",
            columns: ["accountID", "remoteID"],
            unique: true,
        )
    }

    private static func createTaskRelation(_ db: Database) throws {
        try db.create(table: "taskRelation") { table in
            table.primaryKey("localID", .text)
            table.column("accountID", .text).notNull().indexed()
            table.column("taskLocalID", .text)
                .notNull()
                .indexed()
                .references("task", column: "localID", onDelete: .cascade)
            table.column("kind", .text).notNull()
            table.column("otherTaskRemoteID", .integer).notNull()
            table.column("otherProjectRemoteID", .integer).notNull()
            table.column("title", .text).notNull()
            table.column("isDone", .boolean).notNull().defaults(to: false)
        }
        // A pull fully replaces one task's relation set at a time (delete
        // then re-insert), rather than diffing - this is what makes that
        // cheap to look up and clear.
        try db.create(
            index: "taskRelation_on_taskLocalID_kind_otherTaskRemoteID",
            on: "taskRelation",
            columns: ["taskLocalID", "kind", "otherTaskRemoteID"],
            unique: true,
        )
    }

    private static func createTaskReminder(_ db: Database) throws {
        try db.create(table: "taskReminder") { table in
            table.primaryKey("localID", .text)
            table.column("accountID", .text).notNull().indexed()
            table.column("taskLocalID", .text)
                .notNull()
                .indexed()
                .references("task", column: "localID", onDelete: .cascade)
            table.column("position", .integer).notNull().defaults(to: 0)
            table.column("reminder", .datetime).notNull()
            table.column("relativePeriod", .integer).notNull().defaults(to: 0)
            table.column("relativeTo", .text)
        }
        try db.create(
            index: "taskReminder_on_taskLocalID_position",
            on: "taskReminder",
            columns: ["taskLocalID", "position"],
            unique: true,
        )
    }

    private static func addBaseUpdatedAtToMutationQueue(_ db: Database) throws {
        try db.alter(table: "mutationQueueItem") { table in
            table.add(column: "baseUpdatedAt", .datetime)
        }
    }

    /// `project` already contains one row for every saved-filter pseudo
    /// project. Its negative remote id is the only filter data available
    /// there, so backfilled rows deliberately have no pull timestamp: the
    /// query still needs to be fetched from `/filters`.
    static func createSavedFilter(_ db: Database) throws {
        try db.create(table: "savedFilter") { table in
            table.primaryKey("projectLocalID", .text)
                .references("project", column: "localID", onDelete: .cascade)
            table.column("accountID", .text).notNull().indexed()
            table.column("remoteID", .integer).notNull().check { $0 > 0 }
            table.column("query", .text).notNull().defaults(to: "")
            table.column("lastPulledAt", .datetime)
        }
        try db.create(
            index: "savedFilter_on_accountID_remoteID",
            on: "savedFilter",
            columns: ["accountID", "remoteID"],
            unique: true,
        )
        try db.execute(sql: """
        INSERT INTO savedFilter (projectLocalID, accountID, remoteID, query, lastPulledAt)
        SELECT localID, accountID, -remoteID - 1, '', NULL
        FROM project
        WHERE remoteID < -1
        """)
    }

    /// Stores the server snapshot membership for Favorites and saved-filter
    /// pseudo-projects. A failed fetch leaves the previous membership intact.
    private static func createVirtualProjectTask(_ db: Database) throws {
        try db.create(table: "virtualProjectTask") { table in
            table.column("accountID", .text).notNull().indexed()
            table.column("projectLocalID", .text).notNull()
                .references("project", column: "localID", onDelete: .cascade)
            table.column("taskLocalID", .text).notNull()
                .references("task", column: "localID", onDelete: .cascade)
            table.column("position", .integer).notNull().defaults(to: 0)
            table.primaryKey(["projectLocalID", "taskLocalID"])
        }
        try db.create(
            index: "virtualProjectTask_on_taskLocalID",
            on: "virtualProjectTask",
            columns: ["taskLocalID"],
        )
    }

    static func createKanban(_ db: Database) throws {
        try db.execute(sql: """
        CREATE UNIQUE INDEX project_kanban_owner ON project(localID, accountID);
        CREATE UNIQUE INDEX task_kanban_owner ON task(localID, accountID, projectLocalID);
        CREATE TABLE kanbanView (
            localID TEXT PRIMARY KEY NOT NULL,
            accountID TEXT NOT NULL, projectLocalID TEXT NOT NULL,
            remoteID INTEGER NOT NULL, mode TEXT NOT NULL, filterQuery TEXT NOT NULL,
            defaultBucketID INTEGER, doneBucketID INTEGER, lastCompletePullAt DATETIME,
            UNIQUE(accountID, projectLocalID, remoteID),
            UNIQUE(localID, accountID, projectLocalID),
            FOREIGN KEY(projectLocalID, accountID) REFERENCES project(localID, accountID) ON DELETE CASCADE
        );
        CREATE TABLE kanbanBucket (
            localID TEXT PRIMARY KEY NOT NULL,
            accountID TEXT NOT NULL, projectLocalID TEXT NOT NULL, viewLocalID TEXT NOT NULL,
            remoteID INTEGER NOT NULL, title TEXT NOT NULL, position DOUBLE NOT NULL,
            "limit" INTEGER NOT NULL CHECK("limit" >= 0), serverCount INTEGER NOT NULL,
            UNIQUE(viewLocalID, remoteID),
            UNIQUE(localID, viewLocalID, accountID, projectLocalID),
            FOREIGN KEY(viewLocalID, accountID, projectLocalID)
                REFERENCES kanbanView(localID, accountID, projectLocalID) ON DELETE CASCADE
        );
        CREATE TABLE kanbanAssignment (
            accountID TEXT NOT NULL, projectLocalID TEXT NOT NULL, viewLocalID TEXT NOT NULL,
            bucketLocalID TEXT NOT NULL, taskLocalID TEXT NOT NULL, position DOUBLE NOT NULL,
            PRIMARY KEY(viewLocalID, taskLocalID),
            FOREIGN KEY(bucketLocalID, viewLocalID, accountID, projectLocalID)
                REFERENCES kanbanBucket(localID, viewLocalID, accountID, projectLocalID) ON DELETE CASCADE,
            FOREIGN KEY(taskLocalID, accountID, projectLocalID)
                REFERENCES task(localID, accountID, projectLocalID) ON DELETE CASCADE
        );
        CREATE TRIGGER kanban_task_project_change BEFORE UPDATE OF projectLocalID ON task
        WHEN NEW.projectLocalID != OLD.projectLocalID
        BEGIN
            DELETE FROM kanbanAssignment WHERE taskLocalID = OLD.localID;
        END;
        CREATE INDEX kanbanAssignment_task ON kanbanAssignment(taskLocalID);
        CREATE INDEX kanbanAssignment_bucket ON kanbanAssignment(bucketLocalID);
        """)
    }
}

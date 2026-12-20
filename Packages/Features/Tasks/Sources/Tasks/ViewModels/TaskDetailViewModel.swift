import Foundation
import Observation
import VikuDesignSystem
import VikunjaCore
import VikuUI

/// Drives a single task's detail screen. `task` starts as whatever was passed
/// in at navigation time (so the screen shows content immediately, no
/// blank/spinner flash) and `load()` refreshes it from the server.
@MainActor
@Observable
public final class TaskDetailViewModel {
    public private(set) var project: Project
    public private(set) var isMovingProject = false
    public private(set) var task: VikunjaTask
    public private(set) var loadState: ScreenLoadState<Void> = .idle
    /// Every label on the instance, for the label picker sheet to offer —
    /// loaded lazily via `loadAllLabels()` rather than alongside `load()`,
    /// since most task views are never opened.
    public private(set) var labelCatalog = LabelCatalog(labels: [])
    public var allLabels: [Label] {
        labelCatalog.labels
    }

    private var hasRequestedLabels = false
    private var labelCatalogVersion = 0
    /// Candidates for the "add relation" task picker, from the most recent
    /// `searchTasksForRelation(query:)` call.
    public private(set) var relationSearchResults: [VikunjaTask] = []
    /// Every project on the instance, for resolving a relation candidate's
    /// project name in the "add relation" task picker — loaded lazily via
    /// `loadAllProjects()` rather than alongside `load()`, the same reasoning
    /// as `allLabels`/`loadAllLabels()`.
    public private(set) var allProjects: [Project] = []
    /// This task's comments, oldest first (Vikunja's own order). Loaded via
    /// `loadComments()` rather than alongside `load()` — the detail screen
    /// kicks both off together, but keeping them separate means a comments
    /// failure doesn't block the rest of the screen from showing.
    public private(set) var comments: [TaskComment] = []
    public private(set) var commentsLastSuccessfulDownloadAt: Date?
    private var commentsAreLocalOnly = false

    /// Download coverage and transient refresh state are independent of local comments.
    public var commentsNotice: String? {
        if commentsAreLocalOnly {
            return nil
        }
        if synchronization.isRefreshing || commentsLoadState == .loading {
            return commentsLastSuccessfulDownloadAt == nil
                ? String(localized: "Loading comments…", bundle: .module) : nil
        }
        if case let .failure(message) = commentsLoadState {
            return message
        }
        if synchronization.isOffline {
            return commentsLastSuccessfulDownloadAt == nil
                ? String(localized: "Connect to download this task's comments.", bundle: .module)
                : String(
                    localized: "You're offline. There may be comments you haven't downloaded yet.", bundle: .module,
                )
        }
        if synchronization.lastRefreshFailureMessage != nil {
            return String(localized: "Couldn't update comments. Try again.", bundle: .module)
        }
        if commentsLastSuccessfulDownloadAt == nil {
            return String(localized: "This task's comments haven't been downloaded yet.", bundle: .module)
        }
        return nil
    }

    public var canRetryCommentsDownload: Bool {
        guard !commentsAreLocalOnly, !synchronization.isRefreshing, commentsLoadState != .loading else { return false }
        if case .failure = commentsLoadState {
            return true
        }
        return commentsLastSuccessfulDownloadAt == nil || synchronization.lastRefreshFailureMessage != nil
    }

    var isLoadingComments: Bool {
        commentsLoadState == .idle || commentsLoadState == .loading
            || (synchronization.isRefreshing && commentsLastSuccessfulDownloadAt == nil)
    }

    public private(set) var commentsLoadState: ScreenLoadState<Void> = .idle
    /// This task's file attachments, in Vikunja's order (oldest first).
    /// Loaded via `loadAttachments()` on its own load state — same reasoning
    /// as `comments`: a failure here shouldn't blank the rest of the screen.
    public private(set) var attachments: [TaskAttachment] = []
    public private(set) var attachmentsLoadState: ScreenLoadState<Void> = .idle
    public private(set) var isRefreshingAttachments = false
    public private(set) var attachmentsRefreshFailed = false
    public private(set) var isRetryingAttachments = false
    public private(set) var openingAttachmentID: Int?
    private var attachmentsAreOffline = false

    public var attachmentsNotice: String? {
        // Catalog failures own their notice. Being offline is not one: the
        // saved list comes from the last sync and updates on reconnect, and
        // opening a file explains on its own that it needs a connection.
        guard attachmentsLoadState == .loaded, attachmentsRefreshFailed, !attachmentsAreOffline else { return nil }
        return String(localized: "Couldn't update attachments. Showing saved information.", bundle: .module)
    }

    private var isPreparingAttachment = false
    public private(set) var isUploadingAttachment = false
    var isAddingAttachment: Bool {
        isPreparingAttachment || isUploadingAttachment
    }

    public private(set) var isUpdatingDescriptionCheckbox = false
    private(set) var isUpdatingReminders = false

    public var isLoading: Bool {
        loadState == .loading
    }

    /// Why a reminder on this task might not actually fire a push
    /// notification on this device — `nil` when delivery looks fine, or
    /// there are no reminders to warn about. Read from
    /// `NotificationSettingsStore`, the same locally-persisted settings that
    /// drive the toggles in `Features/Settings` (kept in sync with the
    /// server by `WebhookSyncing`) — not a live webhook fetch, so this is a
    /// cheap, synchronous check rather than another network round trip the
    /// screen would need to wait on.
    ///
    /// `DEBUG`-only for now: push notifications aren't a launched feature
    /// yet (the relay is still staging-only, see
    /// `RelayPushRegistrationService.defaultBaseURL`'s own `#if DEBUG`
    /// split) — a reminder itself still fires correctly either way (Vikunja
    /// surfaces it in its own UI regardless of this device's push state),
    /// so showing this warning to every user would read as a real bug
    /// rather than the dev-only caveat it actually is.
    public var reminderDeliveryWarning: ReminderDeliveryWarning? {
        #if DEBUG
        guard !task.reminders.isEmpty, let notificationSettingsStore, let accountID,
              let projectID = task.projectID.remoteValue else { return nil }
        let settings = notificationSettingsStore.settings(for: accountID)
        guard settings.isEnabled else { return .pushDisabled }
        let subscribed = settings.events(for: projectID).contains(.taskReminderFired)
            || settings.userLevelEvents.contains(.taskReminderFired)
        return subscribed ? nil : .eventNotSubscribed
        #else
        return nil
        #endif
    }

    private let repository: TaskRepositoryProtocol
    private let labelRepository: LabelRepositoryProtocol
    private let relationRepository: TaskRelationRepositoryProtocol
    private let commentRepository: TaskCommentRepositoryProtocol
    private let attachmentRepository: TaskAttachmentRepositoryProtocol
    private let projectRepository: ProjectRepositoryProtocol
    private let toastPresenter: ToastPresenting
    let hapticPresenter: HapticFeedbackPresenting
    /// Backs `reminderDeliveryWarning`. Optional, alongside `accountID`, so
    /// tests and any caller that doesn't care about the warning can skip
    /// both — in which case it always reads `nil`.
    private let notificationSettingsStore: NotificationSettingsStore?
    private let accountID: InstanceAccount.ID?
    /// Loads images embedded in the description and comments. The view hands
    /// it to `RichTextView` through the environment; `nil` shows them as
    /// unavailable.
    public let inlineImageLoader: (any InlineImageLoading)?
    private var cachedRelatedTaskIDs: Set<EntityID> = []
    /// Passed through to `makeQuickAddTaskViewModel`'s `QuickAddTaskViewModel`
    /// so an inline-created relation gets the same `#Project`/`p1` shortcut
    /// parsing and live project-screen refresh as the tab bar's own
    /// quick-add. Optional so tests and any caller that doesn't care can
    /// skip both — in which case the inline sheet just has shortcuts off.
    private let syntaxStore: QuickAddSyntaxStore?
    private let taskChangeBroadcaster: TaskChangeBroadcasting?
    let conflictResolver: TaskConflictResolving?
    /// A conflicted edit of this task that the resolution sheet can settle.
    public internal(set) var conflict: TaskConflictReference?
    private let instanceURL: URL?
    private let descriptionDraftRepository: TaskDescriptionDraftRepositoryProtocol?

    /// Bumped at the start of every operation that will eventually write
    /// `task` back — `load()`, `persist(previous:)`, `toggleLabel(_:)`,
    /// `addRelation`/`removeRelation`, and `move(to:)`. Each such operation
    /// captures the token right after bumping it and only commits its result
    /// if the token is still current by the time its request comes back.
    /// Without this, a slower, earlier-issued request (e.g. the screen's own
    /// initial `load()`, or a pull-to-refresh) can resolve after a faster,
    /// later one (a due-date/priority/label edit) and silently overwrite it
    /// with stale data — the edit looks like it didn't stick until the
    /// screen is reopened, even though the server already has it.
    /// `task.id` as a resolved server id, or `nil` for a task created
    /// offline that hasn't synced yet. Attachments still need a server id
    /// (they stay online-only), but labels, relations, and comments are
    /// local-first and take `task.id` (`EntityID`) directly, so they work
    /// for an unsynced task too.
    private var taskID: Int? {
        task.id.remoteValue
    }

    /// Early-exit for the attachment writes below, which still need a real
    /// server id: surfaces the "not possible yet" toast rather than silently
    /// doing nothing or crashing on the missing id.
    private func requireSyncedTaskID() -> Int? {
        guard let taskID else {
            toastPresenter.show(String(localized: "This task hasn't synced yet", bundle: .module), style: .error)
            return nil
        }
        return taskID
    }

    /// Local delete notifications can arrive before the navigation pop finishes.
    /// Keep the detail inert from the start of deletion through dismissal.
    private var isDeletingOrDeleted = false

    private var taskWriteToken = 0
    /// Same guard as `taskWriteToken`, scoped to `comments`/`commentsLoadState`
    /// so a stale `loadComments()` can't erase a comment just posted, edited,
    /// or deleted while it was still in flight.
    private var commentsWriteToken = 0
    /// Same guard as `taskWriteToken`, scoped to `attachments`/`attachmentsLoadState`.
    private var attachmentsWriteToken = 0

    private let synchronization: LocalScreenSync

    public init(
        syncTrigger: SyncTriggering,
        localData: LocalDataObserving,
        task: VikunjaTask,
        project: Project,
        repository: TaskRepositoryProtocol,
        labelRepository: LabelRepositoryProtocol,
        relationRepository: TaskRelationRepositoryProtocol,
        commentRepository: TaskCommentRepositoryProtocol,
        attachmentRepository: TaskAttachmentRepositoryProtocol,
        projectRepository: ProjectRepositoryProtocol,
        toastPresenter: ToastPresenting,
        hapticPresenter: HapticFeedbackPresenting = NoopHapticFeedback(),
        notificationSettingsStore: NotificationSettingsStore? = nil,
        accountID: InstanceAccount.ID? = nil,
        inlineImageLoader: (any InlineImageLoading)? = nil,
        syntaxStore: QuickAddSyntaxStore? = nil,
        taskChangeBroadcaster: TaskChangeBroadcasting? = nil,
        conflictResolver: TaskConflictResolving? = nil,
        descriptionDraftRepository: TaskDescriptionDraftRepositoryProtocol? = nil,
        instanceURL: URL? = nil,
    ) {
        self.synchronization = LocalScreenSync(
            trigger: syncTrigger, localData: localData, toastPresenter: toastPresenter,
        )
        self.task = task
        self.project = project
        self.repository = repository
        self.labelRepository = labelRepository
        self.relationRepository = relationRepository
        self.commentRepository = commentRepository
        self.attachmentRepository = attachmentRepository
        self.projectRepository = projectRepository
        self.toastPresenter = toastPresenter
        self.hapticPresenter = hapticPresenter
        self.notificationSettingsStore = notificationSettingsStore
        self.accountID = accountID
        self.inlineImageLoader = inlineImageLoader
        self.syntaxStore = syntaxStore
        self.taskChangeBroadcaster = taskChangeBroadcaster
        self.conflictResolver = conflictResolver
        self.descriptionDraftRepository = descriptionDraftRepository
        self.instanceURL = instanceURL
        updateRelatedTaskIDsCache()
    }

    public func load() async {
        guard !isDeletingOrDeleted, !isMovingProject, !Task.isCancelled else { return }
        taskWriteToken += 1
        let token = taskWriteToken
        let hadContent = loadState == .loaded
        if !hadContent {
            loadState = .loading
        }
        do {
            try Task.checkCancellation()
            let fetched = try await repository.fetchTask(id: task.id)
            try Task.checkCancellation()
            guard token == taskWriteToken else { return }
            await loadRequestedLabels()
            let fetchedProject = await resolveProject(id: fetched.projectID)
            try Task.checkCancellation()
            guard token == taskWriteToken else { return }
            if let fetchedProject {
                project = fetchedProject
            }
            task = fetched
            updateRelatedTaskIDsCache()
            loadState = .loaded
        } catch {
            guard token == taskWriteToken else { return }
            if error is CancellationError || Task.isCancelled {
                loadState = hadContent ? .loaded : .idle
                return
            }
            let message = (error as? VikunjaError)?.displayMessage ?? error.localizedDescription
            if hadContent {
                toastPresenter.show(message, style: .error)
            } else {
                loadState = .failure(message)
            }
        }
    }

    /// Flips the task's completion state, persists the change, and rolls the
    /// local flip back if the server rejects it — mirrors
    /// `ProjectOverviewViewModel.toggleDone(_:)`.
    public func toggleDone() async {
        let previous = task
        task.isDone.toggle()
        if let message = await persist(previous: previous, completionTarget: !previous.isDone) {
            toastPresenter.show(message, style: .error)
        } else if task.isDone {
            hapticPresenter.play(.success)
        }
    }

    /// Sets (or clears, via `nil`) the due date and persists it, rolling back
    /// on failure the same way `toggleDone()` does.
    public func setDueDate(_ dueDate: Date?) async {
        let previous = task
        task.dueDate = dueDate
        await persist(previous: previous)
    }

    /// Sets the priority and persists it, rolling back on failure the same
    /// way `toggleDone()` does.
    public func setPriority(_ priority: VikunjaTask.Priority) async {
        let previous = task
        task.priority = priority
        await persist(previous: previous)
    }

    /// Sets the title and persists it, rolling back on failure the same way
    /// `toggleDone()` does.
    public func setTitle(_ title: String) async {
        let previous = task
        task.title = title
        await persist(previous: previous)
    }

    /// Sets (or clears, via `nil`) the description and persists it, rolling
    /// back on failure the same way `toggleDone()` does.
    public func setDescription(_ description: String?) async {
        let previous = task
        task.description = description
        await persist(previous: previous)
    }

    #if DEBUG
    private(set) var descriptionDraftUpdatedAt: Date?
    @ObservationIgnored private var descriptionDraftReadID: UUID?

    func refreshDescriptionDraft() async {
        guard let descriptionDraftRepository else { return }
        let id = task.id
        let readID = UUID()
        descriptionDraftReadID = readID
        do {
            let draft = try await descriptionDraftRepository.descriptionDraft(for: id)
            guard !Task.isCancelled, descriptionDraftReadID == readID else { return }
            descriptionDraftUpdatedAt = draft?.updatedAt
        } catch VikunjaError.notFound {
            guard !Task.isCancelled, descriptionDraftReadID == readID else { return }
            descriptionDraftUpdatedAt = nil
        } catch {
            // Retain the last known date if the local store is temporarily unavailable.
        }
    }

    func makeDescriptionEditSession() -> DescriptionEditSession? {
        guard !isDeletingOrDeleted, !isUpdatingDescriptionCheckbox,
              let descriptionDraftRepository
        else { return nil }
        return DescriptionEditSession(task: task, repository: descriptionDraftRepository)
    }

    func saveDescriptionEdit(
        _ draft: TaskDescriptionDraft, replacing originalHTML: String?, for taskID: EntityID,
    ) async throws {
        try Task.checkCancellation()
        guard !isDeletingOrDeleted, let descriptionDraftRepository else { throw VikunjaError.notFound }

        taskWriteToken += 1
        let token = taskWriteToken
        let updated = try await descriptionDraftRepository.saveDescriptionDraft(
            draft, replacing: originalHTML, for: taskID,
        )
        if token == taskWriteToken {
            task = updated
            updateRelatedTaskIDsCache()
        }
    }
    #endif

    /// The source check rejects a tap from a document replaced since rendering.
    /// Keep only one checkbox write in flight; local persistence normally
    /// completes immediately, including while offline. Checking an item (not
    /// unchecking it) plays the success haptic once the change is saved, like
    /// completing a task.
    public func toggleDescriptionCheckbox(at index: Int, in sourceHTML: String) async {
        guard !isDeletingOrDeleted, !isUpdatingDescriptionCheckbox, !Task.isCancelled,
              task.description == sourceHTML,
              let updated = RichText.togglingTaskItem(at: index, in: sourceHTML)
        else { return }
        let isChecking = RichText.isTaskItemChecked(at: index, in: sourceHTML) == false
        isUpdatingDescriptionCheckbox = true
        defer { isUpdatingDescriptionCheckbox = false }
        let previous = task
        task.description = updated
        if let error = await persist(previous: previous) {
            if !Task.isCancelled {
                toastPresenter.show(error, style: .error)
            }
        } else if isChecking {
            hapticPresenter.play(.success)
        }
    }

    func addReminder(_ reminder: TaskReminder) async -> String? {
        await saveReminders(task.reminders + [reminder])
    }

    func addReminderFromDetail(_ reminder: TaskReminder) async {
        if let message = await addReminder(reminder), !Task.isCancelled {
            toastPresenter.show(message, style: .error)
        }
    }

    func updateReminder(at index: Int, matching original: TaskReminder, to reminder: TaskReminder) async -> String? {
        guard task.reminders.indices.contains(index), task.reminders[index] == original else {
            return String(localized: "This reminder has changed. Try again.", bundle: .module)
        }
        var reminders = task.reminders
        reminders[index] = reminder
        return await saveReminders(reminders)
    }

    func removeReminder(at index: Int, matching original: TaskReminder) async -> String? {
        guard task.reminders.indices.contains(index), task.reminders[index] == original else {
            return String(localized: "This reminder has changed. Try again.", bundle: .module)
        }
        var reminders = task.reminders
        reminders.remove(at: index)
        return await saveReminders(reminders)
    }

    private func saveReminders(_ reminders: [TaskReminder]) async -> String? {
        guard !isUpdatingReminders, !isDeletingOrDeleted, !Task.isCancelled else { return nil }
        isUpdatingReminders = true
        defer { isUpdatingReminders = false }
        let previous = task
        task.reminders = reminders
        return await persist(previous: previous)
    }

    /// Loads every label on the instance, for the label picker sheet. Failures
    /// leave `allLabels` at whatever it already was (empty on first failure),
    /// rather than surfacing an error — the sheet just shows fewer/no
    /// suggestions to pick from.
    public func loadAllLabels() async {
        hasRequestedLabels = true
        labelCatalogVersion += 1
        let version = labelCatalogVersion
        if let catalog = try? await labelRepository.fetchLabelCatalog(), version == labelCatalogVersion {
            labelCatalog = catalog
        }
    }

    /// Adds or removes `label` from the task, optimistically, rolling back if
    /// the server rejects it — mirrors `toggleDone()`.
    public func toggleLabel(_ label: Label) async {
        let label = labelCatalog.canonicalLabel(label)
        let previous = task
        taskWriteToken += 1
        let token = taskWriteToken
        if task.labels.contains(where: { labelCatalog.canonicalID(for: $0.id) == label.id }) {
            task.labels.removeAll { labelCatalog.canonicalID(for: $0.id) == label.id }
            do {
                try await labelRepository.removeLabel(label.id, fromTask: task.id)
            } catch {
                guard token == taskWriteToken else { return }
                task = previous
            }
        } else {
            task.labels.append(label)
            do {
                try await labelRepository.addLabel(label.id, toTask: task.id)
            } catch {
                guard token == taskWriteToken else { return }
                task = previous
            }
        }
    }

    private func loadRequestedLabels() async {
        if hasRequestedLabels {
            await loadAllLabels()
        }
    }

    /// Creates a new label on the instance and attaches it to the task.
    /// If attachment fails, the created label remains available in the picker
    /// for retry, but is not selected on the task.
    @discardableResult
    public func createAndAddLabel(title: String, hexColor: String) async -> Label? {
        guard let created = try? await labelRepository.create(Label(id: 0, title: title, hexColor: hexColor)) else {
            return nil
        }
        hasRequestedLabels = true
        labelCatalogVersion += 1
        labelCatalog.labels.append(created)
        await toggleLabel(created)
        await loadAllLabels()
        let canonical = labelCatalog.canonicalLabel(created)
        let attached = task.labels.contains { labelCatalog.canonicalID(for: $0.id) == canonical.id }
        return attached ? canonical : nil
    }

    /// Adds `relation` under `kind` to the task, optimistically, rolling back
    /// if the server rejects it — mirrors `toggleLabel(_:)`. `relation`'s
    /// display fields (title/isDone/projectID) come from wherever the caller
    /// found the other task (e.g. a search/picker), since Vikunja's
    /// create-relation response only echoes ids, not those fields.
    /// `showsToast` is `false` for the inline-create flow
    /// (`makeQuickAddTaskViewModel`), which shows its own combined
    /// creation+linking toast instead. Returns whether the link stuck, so
    /// that caller can tell its own toast apart; every other caller ignores it.
    @discardableResult
    public func addRelation(_ relation: TaskRelation, kind: RelationKind, showsToast: Bool = true) async -> Bool {
        let previous = task
        taskWriteToken += 1
        let token = taskWriteToken
        insertRelation(relation, kind: kind)
        do {
            try await relationRepository.addRelation(kind: kind, otherTaskID: relation.id, toTask: task.id)
            if showsToast {
                toastPresenter.show(String(localized: "Relation added", bundle: .module), style: .success)
            }
            return true
        } catch {
            if token == taskWriteToken {
                task = previous
            }
            return false
        }
    }

    /// Removes `relation` under `kind` from the task, optimistically, rolling
    /// back if the server rejects it — mirrors `toggleLabel(_:)`.
    public func removeRelation(_ relation: TaskRelation, kind: RelationKind) async {
        let previous = task
        taskWriteToken += 1
        let token = taskWriteToken
        deleteRelation(relation, kind: kind)
        do {
            try await relationRepository.removeRelation(kind: kind, otherTaskID: relation.id, fromTask: task.id)
        } catch {
            guard token == taskWriteToken else { return }
            task = previous
        }
    }

    /// Toggles the done state of a subtask or related task from this screen,
    /// optimistically flipping the local `TaskRelation` and rolling back if
    /// the round trip fails. `TaskRelation` is too thin (see its doc comment)
    /// to round-trip through `TaskRepositoryProtocol.update(_:)` on its own,
    /// so this fetches the full related task first, flips its `isDone`, and
    /// persists that, an extra request per toggle.
    public func toggleDone(for relation: TaskRelation, kind: RelationKind) async {
        let previous = task
        taskWriteToken += 1
        let token = taskWriteToken
        let newIsDone = !relation.isDone
        setRelationDone(newIsDone, id: relation.id, kind: kind)
        if newIsDone {
            hapticPresenter.play(.success)
        }
        do {
            var relatedTask = try await repository.fetchTask(id: relation.id)
            relatedTask.isDone = newIsDone
            _ = try await repository.update(relatedTask)
        } catch {
            guard token == taskWriteToken else { return }
            task = previous
        }
    }

    /// Searches every task the account can see for the "add relation" task
    /// picker, excluding the task itself and anything already related to it
    /// (under any relation kind) so the same task can't be picked twice. An
    /// empty or all-whitespace query falls back to `loadRelationSuggestions()`
    /// rather than clearing the results, so the picker never shows a blank
    /// list just because the user cleared their search. Failures leave
    /// `relationSearchResults` empty rather than surfacing an error — the
    /// sheet just shows no candidates.
    public func searchTasksForRelation(query: String) async {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            await loadRelationSuggestions()
            return
        }
        let excludedIDs = relatedTaskIDs.union([task.id])
        let results = await (try? repository.searchTasks(query: query)) ?? []
        relationSearchResults = results.filter { !excludedIDs.contains($0.id) }
    }

    /// Populates `relationSearchResults` with this task's own project's other
    /// tasks before the user has typed anything — most relations (subtasks,
    /// dependencies, blockers) are within the same project, so this saves a
    /// search for the common case. Excludes the task itself and anything
    /// already related to it, the same as `searchTasksForRelation(query:)`.
    public func loadRelationSuggestions() async {
        let excludedIDs = relatedTaskIDs.union([task.id])
        let results = await (try? repository.fetchTasks(projectID: project.id)) ?? []
        relationSearchResults = results.filter { !excludedIDs.contains($0.id) }
    }

    /// Loads every project on the instance, for the "add relation" task
    /// picker to show which project each candidate belongs to. Failures
    /// leave `allProjects` at whatever it already was — the picker just
    /// shows fewer project names, the same tradeoff `loadAllLabels()` makes.
    public func loadAllProjects() async {
        allProjects = await (try? projectRepository.fetchProjects())?.realProjectsOnly() ?? allProjects
    }

    private func resolveProject(id: EntityID) async -> Project? {
        if id == project.id {
            return project
        }
        if let cached = allProjects.first(where: { $0.id == id }) {
            return cached
        }
        return try? await projectRepository.fetchProject(id: id)
    }

    /// Updates the open detail with the destination project after the move is saved.
    @discardableResult
    public func move(to newProject: Project) async -> Bool {
        guard !isMovingProject, !isDeletingOrDeleted, !Task.isCancelled else { return false }
        guard newProject.id.remoteValue != nil else {
            toastPresenter.show(VikunjaError.notFound.displayMessage, style: .error)
            return false
        }
        isMovingProject = true
        defer { isMovingProject = false }
        let previous = task
        taskWriteToken += 1
        let token = taskWriteToken
        task.projectID = newProject.id
        do {
            var updated = try await repository.update(task)
            updated.subtasks = previous.subtasks
            updated.dependsOn = previous.dependsOn
            updated.blocks = previous.blocks
            updated.otherRelations = previous.otherRelations
            if token == taskWriteToken {
                task = updated
                loadState = .loaded
            }
            if !isDeletingOrDeleted, task.projectID == newProject.id {
                project = newProject
            }
            toastPresenter.show(
                String(localized: "Task moved to \(newProject.title)", bundle: .module),
                style: .success,
            )
            return true
        } catch {
            if token == taskWriteToken {
                task = previous
            }
            if !(error is CancellationError) {
                let message = (error as? VikunjaError)?.displayMessage ?? error.localizedDescription
                toastPresenter.show(message, style: .error)
            }
            return false
        }
    }

    /// Queues the task deletion locally. There's nothing left to show on this
    /// screen once it succeeds — the view is expected to pop back.
    public func deleteTask() async -> Bool {
        guard !isDeletingOrDeleted else { return false }
        isDeletingOrDeleted = true
        taskWriteToken += 1
        commentsWriteToken += 1
        attachmentsWriteToken += 1
        do {
            try await repository.delete(id: task.id)
            toastPresenter.show(String(localized: "Task deleted", bundle: .module), style: .success)
            return true
        } catch let error as VikunjaError {
            isDeletingOrDeleted = false
            toastPresenter.show(error.displayMessage, style: .error)
            return false
        } catch {
            isDeletingOrDeleted = false
            toastPresenter.show(error.localizedDescription, style: .error)
            return false
        }
    }

    /// Resolves `relation` to the full task and its project, for navigating
    /// to that task's own detail screen when a relation row is tapped —
    /// `TaskRelation` only carries an id/title/isDone/projectID summary, not
    /// enough to push a `TaskDetailView`. Loads `allProjects` first if it
    /// hasn't been already, mirroring the "add relation" picker's lazy load.
    /// Returns `nil` if either fetch fails, or the project can't be resolved.
    public func loadRelatedTask(_ relation: TaskRelation) async -> (VikunjaTask, Project)? {
        guard let relatedTask = try? await repository.fetchTask(id: relation.id) else { return nil }
        if relation.projectID == project.id {
            return (relatedTask, project)
        }
        if allProjects.isEmpty {
            await loadAllProjects()
        }
        guard let relatedProject = allProjects.first(where: { $0.id == relation.projectID }) else {
            return nil
        }
        return (relatedTask, relatedProject)
    }

    /// Builds a `DuplicateTaskViewModel` for the current task, reusing this
    /// view model's own repositories — lets `TaskDetailView` present the
    /// duplicate sheet without the app target's `AppContainer` needing a
    /// factory for it. `task` is whatever `load()` last refreshed, so its
    /// labels and relations are current.
    public func makeDuplicateTaskViewModel() -> DuplicateTaskViewModel {
        DuplicateTaskViewModel(
            source: task,
            sourceProject: project,
            taskRepository: repository,
            labelRepository: labelRepository,
            relationRepository: relationRepository,
            projectRepository: projectRepository,
            toastPresenter: toastPresenter,
            hapticPresenter: hapticPresenter,
        )
    }

    /// Builds a `QuickAddTaskViewModel` for creating the other side of a
    /// relation inline, from the "add relation"/"add subtask" picker, reusing
    /// this view model's own repositories — same reasoning as
    /// `makeDuplicateTaskViewModel()`. `prefilledTitle` is whatever the user
    /// had already typed into the picker's search field; `relationKind` is
    /// `.subtask` from the Subtasks section's own "Add" button, or whichever
    /// kind `RelationKindPickerSheet` returned for the generic Relations
    /// flow. The returned view model's `onTaskCreated` links the newly
    /// created task back to this one via `addRelation`, suppressing that
    /// call's own toast since the quick-add sheet shows one combined message.
    public func makeQuickAddTaskViewModel(prefilledTitle: String, relationKind: RelationKind) -> QuickAddTaskViewModel {
        let viewModel = QuickAddTaskViewModel(
            preselectedProjectID: project.id,
            preselectedProject: project,
            taskRepository: repository,
            projectRepository: projectRepository,
            toastPresenter: toastPresenter,
            taskChangeBroadcaster: taskChangeBroadcaster,
            syntaxStore: syntaxStore,
            labelRepository: labelRepository,
            relationContext: QuickAddRelationContext(kind: relationKind, parentTaskTitle: task.title),
            onTaskCreated: { [weak self] created in
                guard let self else { return false }
                let relation = TaskRelation(
                    id: created.id, title: created.title,
                    isDone: created.isDone, projectID: created.projectID,
                )
                return await addRelation(relation, kind: relationKind, showsToast: false)
            },
        )
        viewModel.input = prefilledTitle
        return viewModel
    }

    /// Loads this task's comments and exposes initial failures so the detail
    /// screen can provide a retry action.
    public func loadComments() async {
        guard !isDeletingOrDeleted else { return }
        commentsWriteToken += 1
        let token = commentsWriteToken
        let hadContent = commentsLoadState == .loaded
        if !hadContent {
            commentsLoadState = .loading
        }
        do {
            let snapshot = try await commentRepository.fetchCommentSnapshot(taskID: task.id)
            try Task.checkCancellation()
            guard token == commentsWriteToken else { return }
            comments = snapshot.comments
            commentsLastSuccessfulDownloadAt = snapshot.lastSuccessfulDownloadAt
            commentsAreLocalOnly = snapshot.isLocalOnly
            commentsLoadState = .loaded
        } catch is CancellationError {
            guard token == commentsWriteToken else { return }
            commentsLoadState = hadContent ? .loaded : .idle
        } catch {
            guard token == commentsWriteToken else { return }
            let message = (error as? VikunjaError)?.displayMessage ?? error.localizedDescription
            if hadContent {
                toastPresenter.show(message, style: .error)
            } else {
                commentsLoadState = .failure(message)
            }
        }
    }

    /// Shows saved metadata before requesting a complete server catalog.
    /// Background failures preserve the list and use an inline notice.
    public func loadAttachments() async {
        guard !isDeletingOrDeleted else { return }
        guard let taskID else {
            attachments = []
            attachmentsLoadState = .loaded
            return
        }
        attachmentsWriteToken += 1
        let token = attachmentsWriteToken
        var hadContent = attachmentsLoadState == .loaded || !attachments.isEmpty
        attachmentsRefreshFailed = false
        attachmentsAreOffline = false
        isRefreshingAttachments = true
        defer {
            if token == attachmentsWriteToken {
                isRefreshingAttachments = false
            }
        }
        if !hadContent {
            attachmentsLoadState = .loading
        }
        do {
            if !hadContent {
                hadContent = await restoreCachedAttachments(taskID: taskID, token: token)
            }
            try Task.checkCancellation()
            guard token == attachmentsWriteToken else { return }
            let fetched = try await attachmentRepository.fetchAttachments(taskID: taskID)
            try Task.checkCancellation()
            guard token == attachmentsWriteToken else { return }
            attachments = fetched
            attachmentsLoadState = .loaded
        } catch {
            guard token == attachmentsWriteToken else { return }
            handleAttachmentLoadFailure(error, hadContent: hadContent)
        }
    }

    public func retryAttachmentsDownload() async {
        guard !isRetryingAttachments, !isRefreshingAttachments else { return }
        isRetryingAttachments = true
        defer { isRetryingAttachments = false }
        await loadAttachments()
    }

    private func handleAttachmentLoadFailure(_ error: any Error, hadContent: Bool) {
        if error is CancellationError {
            attachmentsLoadState = hadContent ? .loaded : .idle
        } else if hadContent {
            attachmentsAreOffline = (error as? VikunjaError) == .offline
            attachmentsRefreshFailed = true
        } else {
            let message = (error as? VikunjaError) == .offline
                ? String(localized: "Connect to download this task's attachment list.", bundle: .module)
                : (error as? VikunjaError)?.displayMessage ?? error.localizedDescription
            attachmentsLoadState = .failure(message)
        }
    }

    private func restoreCachedAttachments(taskID: Int, token: Int) async -> Bool {
        // Cache read failures must not prevent trying the server.
        guard let snapshot = try? await attachmentRepository.cachedAttachmentSnapshot(taskID: taskID),
              !Task.isCancelled, token == attachmentsWriteToken else { return false }
        attachments = snapshot.attachments
        attachmentsLoadState = .loaded
        return true
    }

    /// Reads the file the user picked through `.fileImporter` off disk and
    /// uploads it. Owning the URL-to-bytes step here (rather than in the view)
    /// keeps the view passive — a read failure surfaces the same toast as any
    /// other unreadable pick, and the upload never starts.
    public func attachFile(at url: URL) async {
        await prepareAttachment {
            await Task.detached { PickedFile(contentsOf: url) }.value
        }
    }

    func canStartAddingAttachment() async -> Bool {
        guard !isAddingAttachment, requireSyncedTaskID() != nil else { return false }
        do {
            try await attachmentRepository.checkAttachmentConnection()
            return !Task.isCancelled
        } catch {
            reportAttachmentUploadFailure(error)
            return false
        }
    }

    func prepareAttachment(_ load: @MainActor () async throws -> PickedFile?) async {
        guard !isAddingAttachment else { return }
        isPreparingAttachment = true
        defer { isPreparingAttachment = false }
        do {
            let picked = try await load()
            try Task.checkCancellation()
            guard let picked else {
                reportAttachmentReadFailure()
                return
            }
            isPreparingAttachment = false
            await uploadAttachment(data: picked.data, fileName: picked.fileName, mimeType: picked.mimeType)
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled {
                reportAttachmentReadFailure()
            }
        }
    }

    public func uploadAttachment(data: Data, fileName: String, mimeType: String) async {
        guard !isAddingAttachment, !Task.isCancelled, let taskID = requireSyncedTaskID() else { return }
        isUploadingAttachment = true
        let needsCatalog = attachmentsLoadState != .loaded
        defer { isUploadingAttachment = false }
        do {
            _ = try await uploadTaskAttachments(data: data, fileName: fileName, mimeType: mimeType, taskID: taskID)
            toastPresenter.show(String(localized: "Attachment added", bundle: .module), style: .success)
        } catch {
            reportAttachmentUploadFailure(error)
        }
        if needsCatalog {
            await loadAttachments()
        }
    }

    #if DEBUG
    enum DescriptionImageUploadError: Error {
        case taskNotSynced
        case unreadable
    }

    func checkDescriptionImageUpload() async throws {
        guard !isDeletingOrDeleted, instanceURL != nil else { throw VikunjaError.notFound }
        guard taskID != nil else { throw DescriptionImageUploadError.taskNotSynced }
        try await attachmentRepository.checkAttachmentConnection()
    }

    func uploadDescriptionImage(_ file: PickedFile) async throws -> String {
        try await checkDescriptionImageUpload()
        guard !isDeletingOrDeleted, !isAddingAttachment, let taskID, let instanceURL else {
            throw TaskAttachmentUploadError.unconfirmed
        }
        isUploadingAttachment = true
        defer { isUploadingAttachment = false }
        let needsCatalog = attachmentsLoadState != .loaded
        let created = try await uploadTaskAttachments(
            data: file.data, fileName: file.fileName, mimeType: file.mimeType, taskID: taskID,
        )
        guard let attachment = created.first else { throw TaskAttachmentUploadError.unconfirmed }
        let url = InlineImageSource.attachmentURL(
            instanceURL: instanceURL, taskID: taskID, attachmentID: attachment.id,
        )
        if needsCatalog {
            Task { await loadAttachments() }
        }
        return url.absoluteString
    }
    #endif

    /// Only confirmed uploads enter the attachment catalog.
    private func uploadTaskAttachments(
        data: Data, fileName: String, mimeType: String, taskID: Int,
    ) async throws -> [TaskAttachment] {
        attachmentsWriteToken += 1
        isRefreshingAttachments = false
        let created = try await attachmentRepository.uploadAttachment(
            data: data, fileName: fileName, mimeType: mimeType, toTask: taskID,
        )
        guard !created.isEmpty else { throw TaskAttachmentUploadError.unconfirmed }
        // A catalog refresh may already have included the new attachments.
        let newAttachments = created.filter { new in !attachments.contains { $0.id == new.id } }
        attachmentsWriteToken += 1
        isRefreshingAttachments = false
        attachments.append(contentsOf: newAttachments)
        attachmentsLoadState = .loaded
        return created
    }

    private func reportAttachmentUploadFailure(_ error: any Error) {
        guard !Task.isCancelled, !(error is CancellationError) else { return }
        let message = switch error {
        case VikunjaError.offline:
            String(localized: "Connect to add attachments.", bundle: .module)
        case let vikunjaError as VikunjaError:
            vikunjaError.displayMessage
        default:
            error.localizedDescription
        }
        toastPresenter.show(message, style: .error)
    }

    /// Downloads an attachment's bytes for preview or sharing. Returns `nil`
    /// and surfaces a toast on failure — the caller shows nothing rather than
    /// a broken preview.
    public func attachmentData(for attachment: TaskAttachment) async -> Data? {
        guard let taskID = requireSyncedTaskID(), openingAttachmentID == nil else { return nil }
        openingAttachmentID = attachment.id
        defer { openingAttachmentID = nil }
        do {
            let data = try await attachmentRepository.downloadAttachment(
                attachment.id,
                fromTask: taskID,
                previewSize: nil,
            )
            try Task.checkCancellation()
            return data
        } catch is CancellationError {
            return nil
        } catch let error as VikunjaError {
            let message = error == .offline
                ? String(localized: "Connect to open this file.", bundle: .module) : error.displayMessage
            toastPresenter.show(message, style: .error)
            return nil
        } catch {
            toastPresenter.show(error.localizedDescription, style: .error)
            return nil
        }
    }

    /// Downloads an attachment's bytes and stages them to a temp file for
    /// QuickLook, returning the file URL the view presents. The bearer-authed
    /// download can't be handed to QuickLook as a remote URL, so the bytes and
    /// the disk write both belong here, not in the view. Returns `nil` (and the
    /// download surfaces its own toast) if either step fails.
    public func attachmentPreviewURL(for attachment: TaskAttachment) async -> URL? {
        guard let data = await attachmentData(for: attachment) else { return nil }
        return AttachmentPreviewFile.write(data, named: attachment.fileName)
    }

    /// Downloads the original of an image embedded in the description or a
    /// comment and stages it for QuickLook, the same way
    /// `attachmentPreviewURL(for:)` does for the attachment list. Returns
    /// `nil` (with a toast) when it can't be loaded.
    public func inlineImagePreviewURL(for image: RichTextImage) async -> URL? {
        guard let inlineImageLoader else { return nil }
        do {
            let data = try await inlineImageLoader.imageData(for: image.source, variant: .original)
            // Shared downloads may finish after this screen's request was cancelled.
            try Task.checkCancellation()
            let baseName = image.alt ?? String(localized: "Image", bundle: .module)
            return AttachmentPreviewFile.write(data, named: AttachmentPreviewFile.imageFileName(baseName, for: data))
        } catch is CancellationError {
            return nil
        } catch {
            toastPresenter.show(String(localized: "Couldn't open the image", bundle: .module), style: .error)
            return nil
        }
    }

    /// Deletes `attachment`, optimistically removing it and restoring the
    /// whole list if the server rejects it — mirrors `deleteComment(_:)`.
    public func deleteAttachment(_ attachment: TaskAttachment) async {
        guard let taskID = requireSyncedTaskID() else { return }
        let previous = attachments
        attachmentsWriteToken += 1
        let token = attachmentsWriteToken
        isRefreshingAttachments = false
        attachments.removeAll { $0.id == attachment.id }
        do {
            try await attachmentRepository.deleteAttachment(attachment.id, fromTask: taskID)
            attachmentsWriteToken += 1
            isRefreshingAttachments = false
            attachments.removeAll { $0.id == attachment.id }
            toastPresenter.show(String(localized: "Attachment deleted", bundle: .module), style: .success)
        } catch {
            guard token == attachmentsWriteToken else { return }
            attachments = previous
            toastPresenter.show(String(localized: "Couldn't delete attachment", bundle: .module), style: .error)
        }
    }

    /// Surfaces a toast when the file the user picked can't be read off disk
    /// (a security-scoped resource that won't open, an unreadable path) —
    /// the upload never starts in that case.
    public func reportAttachmentReadFailure() {
        toastPresenter.show(String(localized: "Couldn't read that file", bundle: .module), style: .error)
    }

    /// Posts a new comment and appends it to `comments`. The local-first
    /// repository returns the already-committed local row immediately (with
    /// a local id and the cached current user as author), so this appends
    /// straight away; the queued create later rewrites it with the server's
    /// id/author/timestamps.
    @discardableResult
    public func addComment(_ text: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        commentsWriteToken += 1
        do {
            let created = try await commentRepository.addComment(trimmed, toTask: task.id)
            // Bumping the token above means a slower, already in-flight
            // `loadComments()` will drop its (now stale) response instead of
            // overwriting `comments` and erasing this one. Guard the append
            // itself against double-counting in the rarer case where that
            // slower load actually already landed this same comment.
            if !comments.contains(where: { $0.id == created.id }) {
                comments.append(created)
            }
            return true
        } catch {
            toastPresenter.show(String(localized: "Couldn't post comment", bundle: .module), style: .error)
            return false
        }
    }

    /// Replaces `comment`'s body with `newText`, restoring the whole list if
    /// the local write fails — mirrors `deleteComment(_:)`. The local-first
    /// repository commits the edit immediately (and coalesces it into a
    /// still-pending create when the comment hasn't synced yet), so the
    /// returned `TaskComment` replaces the row in `comments`. No-ops on
    /// blank text or an unknown comment id.
    public func editComment(_ comment: TaskComment, newText: String) async {
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, comments.contains(where: { $0.id == comment.id }) else { return }
        commentsWriteToken += 1
        do {
            let updated = try await commentRepository.updateComment(comment.id, text: trimmed, onTask: task.id)
            // Re-resolve the index instead of reusing the one captured
            // before the `await`: a concurrent `loadComments()` or
            // `deleteComment(_:)` landing in between could have reshuffled
            // or shrunk the array, making the earlier index stale (or
            // out of bounds).
            guard let index = comments.firstIndex(where: { $0.id == comment.id }) else { return }
            comments[index] = updated
        } catch {
            toastPresenter.show(String(localized: "Couldn't update comment", bundle: .module), style: .error)
        }
    }

    /// Deletes `comment` from the task, optimistically removing it from
    /// `comments` and restoring the whole list if the local write fails —
    /// mirrors `removeRelation(_:kind:)`. When online, the queued delete
    /// drains immediately; a server rejection surfaces through the sync
    /// engine's retry/failure state rather than rolling this list back. No
    /// author check: whether the current user may delete this comment is the
    /// server's call.
    public func deleteComment(_ comment: TaskComment) async {
        let previous = comments
        commentsWriteToken += 1
        let token = commentsWriteToken
        comments.removeAll { $0.id == comment.id }
        do {
            try await commentRepository.deleteComment(comment.id, fromTask: task.id)
        } catch {
            guard token == commentsWriteToken else { return }
            comments = previous
            toastPresenter.show(String(localized: "Couldn't delete comment", bundle: .module), style: .error)
        }
    }

    /// Resolves `id` to a project title — the current task's own project
    /// (always known, no network needed) or, once `loadAllProjects()` has
    /// run, any other project on the instance. Returns `nil` if `id` isn't
    /// the current project and hasn't been loaded into `allProjects` yet.
    public func projectTitle(forProjectID id: EntityID) -> String? {
        if id == project.id {
            return project.title
        }
        return allProjects.first { $0.id == id }?.title
    }

    /// Every task id already related to this one, across `subtasks`,
    /// `dependsOn`, `blocks`, and every kind in `otherRelations` — used to
    /// exclude already-related tasks from the relation search results. Cached
    /// on demand and updated whenever relations change.
    private var relatedTaskIDs: Set<EntityID> {
        cachedRelatedTaskIDs
    }

    private func updateRelatedTaskIDsCache() {
        var ids = Set((task.subtasks + task.dependsOn + task.blocks).map(\.id))
        for relations in task.otherRelations.values {
            ids.formUnion(relations.map(\.id))
        }
        cachedRelatedTaskIDs = ids
    }

    /// Routes `relation` into whichever of `task`'s relation properties
    /// `kind` corresponds to — the named `subtasks`/`dependsOn`/`blocks`
    /// fields for those three kinds, `otherRelations` for everything else.
    private func insertRelation(_ relation: TaskRelation, kind: RelationKind) {
        task.addRelation(relation, kind: kind)
        updateRelatedTaskIDsCache()
    }

    /// Flips the matching `TaskRelation`'s `isDone` in whichever of `task`'s
    /// relation properties `kind` corresponds to, mirroring `insertRelation`'s
    /// routing. A no-op if `id` isn't present under `kind` (stale local state).
    private func setRelationDone(_ isDone: Bool, id: EntityID, kind: RelationKind) {
        switch kind {
        case .subtask:
            if let index = task.subtasks.firstIndex(where: { $0.id == id }) {
                task.subtasks[index].isDone = isDone
            }
        case .blocked:
            if let index = task.dependsOn.firstIndex(where: { $0.id == id }) {
                task.dependsOn[index].isDone = isDone
            }
        case .blocking:
            if let index = task.blocks.firstIndex(where: { $0.id == id }) {
                task.blocks[index].isDone = isDone
            }
        default:
            if let index = task.otherRelations[kind]?.firstIndex(where: { $0.id == id }) {
                task.otherRelations[kind]?[index].isDone = isDone
            }
        }
    }

    private func deleteRelation(_ relation: TaskRelation, kind: RelationKind) {
        switch kind {
        case .subtask: task.subtasks.removeAll { $0.id == relation.id }
        case .blocked: task.dependsOn.removeAll { $0.id == relation.id }
        case .blocking: task.blocks.removeAll { $0.id == relation.id }
        default:
            task.otherRelations[kind]?.removeAll { $0.id == relation.id }
            if task.otherRelations[kind]?.isEmpty == true {
                task.otherRelations[kind] = nil
            }
        }
        updateRelatedTaskIDsCache()
    }

    /// Persists the currently-staged `task` edit, rolling back to `previous`
    /// if the server rejects it.
    ///
    /// Vikunja manages relations through their own endpoint rather than the
    /// task update body (see `TaskDTO.relatedTasks`), so `update(_:)`'s
    /// response doesn't carry `subtasks`/`dependsOn`/`blocks`/`otherRelations`
    /// back — carrying over what's already loaded instead of taking the
    /// response as-is is what keeps those sections from disappearing after an
    /// edit.
    @discardableResult
    private func persist(previous: VikunjaTask, completionTarget: Bool? = nil) async -> String? {
        taskWriteToken += 1
        let token = taskWriteToken
        do {
            let updated = try await updatePreservingRelations(task)
            guard token == taskWriteToken else { return nil }
            task = updated
        } catch {
            guard token == taskWriteToken else { return nil }
            task = previous
            if let completionTarget, let error = error as? VikunjaError {
                return error.completionFailureMessage(isDone: completionTarget)
            }
            return (error as? VikunjaError)?.displayMessage ?? error.localizedDescription
        }
        return nil
    }

    private func updatePreservingRelations(_ edited: VikunjaTask) async throws -> VikunjaTask {
        var updated = try await repository.update(edited)
        updated.subtasks = edited.subtasks
        updated.dependsOn = edited.dependsOn
        updated.blocks = edited.blocks
        updated.otherRelations = edited.otherRelations
        return updated
    }

    public func start() async {
        await synchronization.start(
            scope: .task(task.id),
            reload: { await load(); await loadComments() },
            onInitialFailure: { message in toastPresenter.show(message, style: .error) },
        )
    }

    public func observeLocalChanges() async {
        await synchronization.observe {
            await load()
            await loadComments()
            // Offline shows no retry button, so the next local change (such
            // as the sync that runs on reconnect) refreshes the list instead.
            if attachmentsAreOffline, !isRefreshingAttachments {
                await loadAttachments()
            }
        }
    }

    public func retryCommentsDownload() async {
        guard canRetryCommentsDownload else { return }
        await synchronization.refresh(scope: .comments(task.id), reload: { await loadComments() })
    }

    public func refresh() async {
        if await synchronization.refresh(scope: .task(task.id), reload: { await load(); await loadComments() }) {
            await loadAttachments()
        }
    }
}

/// The reason `TaskDetailViewModel.reminderDeliveryWarning` surfaces a
/// warning in the Reminders section — the view maps each case to its own
/// message; see `RemindersSection`.
public enum ReminderDeliveryWarning: Equatable, Sendable {
    /// The app-level push master switch (`NotificationSettings.isEnabled`)
    /// is off — nothing fires regardless of per-project/user subscriptions.
    case pushDisabled
    /// Push is on, but neither this task's project nor the user-level
    /// webhook subscribes to `WebhookEvent.taskReminderFired`.
    case eventNotSubscribed
}

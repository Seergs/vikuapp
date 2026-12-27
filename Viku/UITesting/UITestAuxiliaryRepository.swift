#if DEBUG
import Foundation
import VikunjaCore

nonisolated enum UITestFixtureError: Error {
    case unsupported(String)
}

/// Minimal auxiliary catalogs for the fixture. Unimplemented commands fail
/// explicitly; no method can fall back to a live network adapter.
actor UITestAuxiliaryRepository: AuthServiceProtocol, LabelRepositoryProtocol, UserRepositoryProtocol,
    TaskRelationRepositoryProtocol,
    TaskCommentRepositoryProtocol, TaskAttachmentRepositoryProtocol, BucketRepositoryProtocol,
    FilterRepositoryProtocol, WebhookRepositoryProtocol {
    /// Relations and board cards belong to the fixture's tasks. `nil` only for an unknown instance.
    private let tasks: UITestTaskRepository?
    private let allowsFixtureSignIn: Bool

    init(tasks: UITestTaskRepository? = nil, allowsFixtureSignIn: Bool = false) {
        self.tasks = tasks
        self.allowsFixtureSignIn = allowsFixtureSignIn
    }

    func login(_ credentials: LoginCredentials) async throws -> AuthSession {
        guard allowsFixtureSignIn, credentials.username == "uitester", credentials.password == "fixture-password" else {
            throw VikunjaError.unauthorized
        }
        guard credentials.totpPasscode == "123456" else { throw VikunjaError.totpRequired }
        return try await signInSession(token: "fixture-session")
    }

    func loginWithAPIToken(_ token: String) async throws -> AuthSession {
        guard allowsFixtureSignIn, token == "vkj_fixture" else { throw VikunjaError.unauthorized }
        return try await signInSession(token: token)
    }

    private func signInSession(token: String) async throws -> AuthSession {
        var user = try await fetchCurrentUser()
        user.name = "Taylor"
        return AuthSession(token: token, user: user)
    }

    func loginWithOIDC(provider: OIDCProvider, code: String, redirectURI: URL) async throws -> AuthSession {
        throw UITestFixtureError.unsupported("loginWithOIDC")
    }

    nonisolated func makeOAuthAuthorizationRequest(
        frontendURL _: URL,
        clientID _: String,
        redirectURI _: URL,
    ) throws -> OAuthAuthorizationRequest {
        throw UITestFixtureError.unsupported("makeOAuthAuthorizationRequest")
    }

    func loginWithOAuth(code _: String, request _: OAuthAuthorizationRequest) async throws -> AuthSession {
        throw UITestFixtureError.unsupported("loginWithOAuth")
    }

    func logout(accessToken _: String) async throws {}

    func fetchLabels() async throws -> [Label] {
        [UITestFixtures.navigationLabel]
    }

    func create(_ label: Label) async throws -> Label {
        throw UITestFixtureError.unsupported("create")
    }

    func update(_ label: Label) async throws -> Label {
        throw UITestFixtureError.unsupported("update")
    }

    func delete(id: EntityID) async throws {
        throw UITestFixtureError.unsupported("delete")
    }

    func addLabel(_ labelID: EntityID, toTask taskID: EntityID) async throws {
        throw UITestFixtureError.unsupported("addLabel")
    }

    func removeLabel(_ labelID: EntityID, fromTask taskID: EntityID) async throws {
        throw UITestFixtureError.unsupported("removeLabel")
    }

    func fetchCurrentUser() async throws -> User {
        User(id: 1, username: "uitester", defaultProjectID: 1, quickAddMagicMode: .disabled)
    }

    func updateQuickAddMagicMode(_ mode: QuickAddMagicMode) async throws -> User {
        throw UITestFixtureError.unsupported("updateQuickAddMagicMode")
    }

    func updateDefaultProject(id: Int?) async throws -> User {
        throw UITestFixtureError.unsupported("updateDefaultProject")
    }

    func updateOverdueTasksRemindersTime(_ time: String) async throws -> User {
        throw UITestFixtureError.unsupported("updateOverdueTasksRemindersTime")
    }

    func addRelation(kind: RelationKind, otherTaskID: EntityID, toTask taskID: EntityID) async throws {
        guard let tasks else { throw UITestFixtureError.unsupported("addRelation") }
        try await tasks.addRelation(kind: kind, otherTaskID: otherTaskID, toTask: taskID)
    }

    func removeRelation(kind: RelationKind, otherTaskID: EntityID, fromTask taskID: EntityID) async throws {
        throw UITestFixtureError.unsupported("removeRelation")
    }

    func fetchComments(taskID: EntityID) async throws -> [TaskComment] {
        []
    }

    func addComment(_ text: String, toTask taskID: EntityID) async throws -> TaskComment {
        throw UITestFixtureError.unsupported("addComment")
    }

    func updateComment(_ commentID: EntityID, text: String, onTask taskID: EntityID) async throws -> TaskComment {
        throw UITestFixtureError.unsupported("updateComment")
    }

    func deleteComment(_ commentID: EntityID, fromTask taskID: EntityID) async throws {
        throw UITestFixtureError.unsupported("deleteComment")
    }

    func cachedAttachmentSnapshot(taskID: Int) async throws -> TaskAttachmentSnapshot? {
        nil
    }

    func fetchAttachments(taskID: Int) async throws -> [TaskAttachment] {
        []
    }

    func uploadAttachment(
        data: Data,
        fileName: String,
        mimeType: String,
        toTask taskID: Int,
    ) async throws -> [TaskAttachment] {
        throw UITestFixtureError.unsupported("uploadAttachment")
    }

    func downloadAttachment(
        _ id: Int,
        fromTask taskID: Int,
        previewSize: AttachmentPreviewSize?,
    ) async throws -> Data {
        if taskID == 2, id == 1 {
            // A 64 × 64 PNG for the image-only task description.
            let image = """
            iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAeklEQVR4nO3PUQkAIBTAwFfPYgYxqSH8OITB\
            Atxm7fN1wwUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAW\
            NKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWPHYBO5MRWgdz2wMAAAAASUVORK5CYII=
            """
            if let data = Data(base64Encoded: image) {
                return data
            }
        }
        if taskID == 2, id == 7,
           let data = Data(base64Encoded: UITestFixtures.attachmentPNG, options: .ignoreUnknownCharacters) {
            return data
        }
        if taskID == 2, id == 9,
           let data = Data(base64Encoded: UITestFixtures.portraitAttachmentPNG, options: .ignoreUnknownCharacters) {
            try await Task.sleep(for: .seconds(8))
            return data
        }
        if taskID == 2, id == 8 {
            throw VikunjaError.offline
        }
        throw UITestFixtureError.unsupported("downloadAttachment")
    }

    func deleteAttachment(_ id: Int, fromTask taskID: Int) async throws {
        throw UITestFixtureError.unsupported("deleteAttachment")
    }

    func setTaskPosition(taskID: Int, viewID: Int, position: Double) async throws -> TaskViewPosition {
        throw UITestFixtureError.unsupported("setTaskPosition")
    }

    func downloadBoard(projectID: Int, viewID: Int?) async throws -> KanbanDownload {
        let board = viewID ?? (projectID == -2 ? 13 : 11)
        let column: KanbanBucket = switch (projectID, board) {
        case (1, 11):
            try await KanbanBucket(id: 101, title: "Sprint queue", tasks: tasks?.fetchTasks(projectID: 1) ?? [])
        case (1, 12): KanbanBucket(id: 201, title: "Support inbox")
        case (-2, 13): KanbanBucket(id: 301, title: "Filter queue")
        default: throw VikunjaError.notFound
        }
        return KanbanDownload(
            viewID: board, mode: "manual", filterQuery: "", defaultBucketID: column.id, doneBucketID: nil,
            buckets: [column],
        )
    }

    func fetchBuckets(projectID: Int) async throws -> [KanbanBucket] {
        []
    }

    func fetchKanbanViews(projectID: Int) async throws -> [KanbanViewSummary] {
        switch projectID {
        case 1: [KanbanViewSummary(id: 11, title: "Sprint"), KanbanViewSummary(id: 12, title: "Support")]
        case -2: [KanbanViewSummary(id: 13, title: "Filter board")]
        default: []
        }
    }

    func moveTask(taskID: Int, toBucketID: Int, projectID: Int, viewID: Int?) async throws -> VikunjaTask {
        throw UITestFixtureError.unsupported("moveTask")
    }

    func createTask(_ task: VikunjaTask, bucketID: Int, projectID: Int) async throws -> VikunjaTask {
        throw UITestFixtureError.unsupported("createTask")
    }

    func fetchFilter(id: Int) async throws -> SavedFilterDetail {
        let filter = UITestFixtures.savedFilterProject
        guard id == filter.savedFilterID else { throw VikunjaError.notFound }
        return SavedFilterDetail(
            id: id, title: filter.title, description: filter.description ?? "",
            isFavorite: filter.isFavorite, query: "",
        )
    }

    func renameFilter(id: Int, title: String) async throws -> SavedFilterDetail {
        throw UITestFixtureError.unsupported("renameFilter")
    }

    func deleteFilter(id: Int) async throws {
        throw UITestFixtureError.unsupported("deleteFilter")
    }

    func fetchWebhooks(projectID: Int) async throws -> [Webhook] {
        []
    }

    func createWebhook(projectID: Int, targetURL: URL, events: [WebhookEvent], secret: String?) async throws -> Webhook {
        throw UITestFixtureError.unsupported("createWebhook")
    }

    func updateWebhook(projectID: Int, _ webhook: Webhook) async throws -> Webhook {
        throw UITestFixtureError.unsupported("updateWebhook")
    }

    func deleteWebhook(projectID: Int, webhookID: Int) async throws {
        throw UITestFixtureError.unsupported("deleteWebhook")
    }

    func fetchAvailableEvents() async throws -> [WebhookEvent] {
        []
    }

    func fetchUserWebhooks() async throws -> [Webhook] {
        []
    }

    func createUserWebhook(targetURL: URL, events: [WebhookEvent], secret: String?) async throws -> Webhook {
        throw UITestFixtureError.unsupported("createUserWebhook")
    }

    func updateUserWebhook(_ webhook: Webhook) async throws -> Webhook {
        throw UITestFixtureError.unsupported("updateUserWebhook")
    }

    func deleteUserWebhook(webhookID: Int) async throws {
        throw UITestFixtureError.unsupported("deleteUserWebhook")
    }

    func fetchAvailableUserEvents() async throws -> [WebhookEvent] {
        []
    }
}
#endif

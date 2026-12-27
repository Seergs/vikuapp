import Foundation
import VikunjaCore

enum VikunjaEndpoints {
    static func info() -> Endpoint {
        Endpoint(path: "/api/v1/info")
    }

    static func login(_ credentials: LoginCredentials) throws -> Endpoint {
        try .encoding(
            path: "/api/v1/login",
            method: .post,
            body: LoginRequestDTO(
                username: credentials.username,
                password: credentials.password,
                totpPasscode: credentials.totpPasscode,
                longToken: credentials.longToken,
            ),
        )
    }

    /// Exchanges an OIDC authorization code for a Vikunja session. Mirrors
    /// Vikunja's Go `openid.Callback` struct (`code`, `scope`, `redirect_url`)
    /// — `redirectURL` must be the exact URI used in the authorization
    /// request that produced `code`; Vikunja's backend forwards it verbatim
    /// to the provider's token endpoint, which requires an exact match.
    static func oidcCallback(providerKey: String, code: String, scope: String, redirectURL: URL) throws -> Endpoint {
        try .encoding(
            path: "/api/v1/auth/openid/\(providerKey)/callback",
            method: .post,
            body: OIDCCallbackRequestDTO(code: code, scope: scope, redirectURL: redirectURL.absoluteString),
        )
    }

    /// Redeems an authorization code from the instance's OAuth authorization
    /// server (2.3.0+) for an access token and a refresh token. Needs no
    /// authentication: the code and its PKCE verifier are the credential.
    static func oauthToken(code: String, request: OAuthAuthorizationRequest) throws -> Endpoint {
        try .encoding(
            path: "/api/v1/oauth/token",
            method: .post,
            body: OAuthTokenRequestDTO(code: code, request: request),
        )
    }

    /// Renews a still-valid JWT on pre-2.0 servers — Bearer-authed with that
    /// JWT itself, no body. On v2.0+ servers this rejects user tokens; use
    /// `userTokenRefresh(refreshToken:)` instead.
    static func userTokenRenew() -> Endpoint {
        Endpoint(path: "/api/v1/user/token", method: .post)
    }

    /// Renews a v2.0+ session using its refresh-token cookie (no Bearer
    /// header — the cookie itself is the credential, and rotates on use).
    static func userTokenRefresh(refreshToken: String) -> Endpoint {
        Endpoint(
            path: "/api/v1/user/token/refresh",
            method: .post,
            additionalHeaders: ["Cookie": "vikunja_refresh_token=\(refreshToken)"],
        )
    }

    /// Deletes the session `accessToken` belongs to (2.0+). The server reads
    /// the session id from the JWT itself. On an OIDC session newer servers
    /// also return the provider's logout URL, which this app ignores:
    /// following it would sign the person out of the provider everywhere,
    /// not just out of Viku.
    static func logout(accessToken: String) -> Endpoint {
        Endpoint(
            path: "/api/v1/user/logout",
            method: .post,
            additionalHeaders: ["Authorization": "Bearer \(accessToken)"],
        )
    }

    static func tasks(projectID: Int, page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v1/projects/\(projectID)/tasks",
            queryItems: page.map { [URLQueryItem(name: "page", value: String($0))] } ?? [],
        )
    }

    static func task(id: Int) -> Endpoint {
        Endpoint(path: "/api/v1/tasks/\(id)")
    }

    static func createTask(projectID: Int, dto: TaskDTO) throws -> Endpoint {
        try .encoding(path: "/api/v1/projects/\(projectID)/tasks", method: .put, body: dto)
    }

    static func updateTask(id: Int, dto: TaskDTO) throws -> Endpoint {
        try .encoding(path: "/api/v1/tasks/\(id)", method: .post, body: dto)
    }

    static func deleteTask(id: Int) -> Endpoint {
        Endpoint(path: "/api/v1/tasks/\(id)", method: .delete)
    }

    static func updateTasksInBulk(dto: TaskBulkUpdateRequestDTO) throws -> Endpoint {
        try .encoding(path: "/api/v1/tasks/bulk", method: .post, body: dto)
    }

    /// `GET /api/v1/tasks` (not `/tasks/all` — that path was renamed for
    /// consistency with other collection endpoints in
    /// go-vikunja/vikunja#1988; on a server past that change, the old path
    /// gets matched by `/tasks/{id}` instead, with `id="all"` failing to
    /// bind as an int — a 400 "Invalid model provided").
    static func searchTasks(query: String, page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v1/tasks",
            queryItems: [URLQueryItem(name: "s", value: query)]
                + (page.map { [URLQueryItem(name: "page", value: String($0))] } ?? []),
        )
    }

    static func projects(page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v1/projects",
            queryItems: page.map { [URLQueryItem(name: "page", value: String($0))] } ?? [],
        )
    }

    static func project(id: Int) -> Endpoint {
        Endpoint(path: "/api/v1/projects/\(id)")
    }

    static func createProject(dto: ProjectDTO) throws -> Endpoint {
        try .encoding(path: "/api/v1/projects", method: .put, body: dto)
    }

    static func updateProject(id: Int, dto: ProjectDTO) throws -> Endpoint {
        try .encoding(path: "/api/v1/projects/\(id)", method: .post, body: dto)
    }

    static func deleteProject(id: Int) -> Endpoint {
        Endpoint(path: "/api/v1/projects/\(id)", method: .delete)
    }

    static func labels(page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v1/labels",
            queryItems: page.map { [URLQueryItem(name: "page", value: String($0))] } ?? [],
        )
    }

    static func createLabel(dto: LabelDTO) throws -> Endpoint {
        try .encoding(path: "/api/v1/labels", method: .put, body: dto)
    }

    static func updateLabel(id: Int, dto: LabelDTO) throws -> Endpoint {
        try .encoding(path: "/api/v1/labels/\(id)", method: .post, body: dto)
    }

    static func deleteLabel(id: Int) -> Endpoint {
        Endpoint(path: "/api/v1/labels/\(id)", method: .delete)
            .succeeding(on: .labelDoesNotExist)
    }

    static func addLabelToTask(taskID: Int, labelID: Int) throws -> Endpoint {
        try .encoding(
            path: "/api/v1/tasks/\(taskID)/labels",
            method: .put,
            body: TaskLabelDTO(labelId: labelID),
        )
        .succeeding(on: .labelAlreadyOnTask)
    }

    static func removeLabelFromTask(taskID: Int, labelID: Int) -> Endpoint {
        Endpoint(path: "/api/v1/tasks/\(taskID)/labels/\(labelID)", method: .delete)
    }

    static func createTaskRelation(taskID: Int, kind: RelationKind, otherTaskID: Int) throws -> Endpoint {
        try .encoding(
            path: "/api/v1/tasks/\(taskID)/relations",
            method: .put,
            body: CreateTaskRelationDTO(relationKind: kind.rawValue, otherTaskId: otherTaskID),
        )
        .succeeding(on: .relationAlreadyExists)
    }

    static func deleteTaskRelation(taskID: Int, kind: RelationKind, otherTaskID: Int) -> Endpoint {
        Endpoint(path: "/api/v1/tasks/\(taskID)/relations/\(kind.rawValue)/\(otherTaskID)", method: .delete)
            .succeeding(on: .relationDoesNotExist)
    }

    static func comments(taskID: Int, page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v1/tasks/\(taskID)/comments",
            queryItems: page.map { [URLQueryItem(name: "page", value: String($0))] } ?? [],
        )
    }

    static func createComment(taskID: Int, text: String) throws -> Endpoint {
        try .encoding(
            path: "/api/v1/tasks/\(taskID)/comments",
            method: .put,
            body: CommentRequestDTO(comment: text),
        )
    }

    static func updateComment(taskID: Int, commentID: Int, text: String) throws -> Endpoint {
        try .encoding(
            path: "/api/v1/tasks/\(taskID)/comments/\(commentID)",
            method: .post,
            body: CommentRequestDTO(comment: text),
        )
    }

    static func deleteComment(taskID: Int, commentID: Int) -> Endpoint {
        Endpoint(path: "/api/v1/tasks/\(taskID)/comments/\(commentID)", method: .delete)
            .succeeding(on: .commentDoesNotExist)
    }

    static func taskAttachments(taskID: Int, page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v1/tasks/\(taskID)/attachments",
            queryItems: page.map { [URLQueryItem(name: "page", value: String($0))] } ?? [],
        )
    }

    static func uploadTaskAttachment(taskID: Int, form: MultipartFormData) -> Endpoint {
        .multipart(path: "/api/v1/tasks/\(taskID)/attachments", method: .put, form: form)
    }

    static func downloadTaskAttachment(
        taskID: Int,
        attachmentID: Int,
        previewSize: AttachmentPreviewSize?,
    ) -> Endpoint {
        let queryItems = previewSize.map { [URLQueryItem(name: "preview_size", value: $0.rawValue)] } ?? []
        return Endpoint(
            path: "/api/v1/tasks/\(taskID)/attachments/\(attachmentID)",
            queryItems: queryItems,
            timeoutInterval: Endpoint.attachmentTransferTimeout,
        )
    }

    static func deleteTaskAttachment(taskID: Int, attachmentID: Int) -> Endpoint {
        Endpoint(path: "/api/v1/tasks/\(taskID)/attachments/\(attachmentID)", method: .delete)
    }

    static func currentUser() -> Endpoint {
        Endpoint(path: "/api/v1/user")
    }

    /// Verified against Vikunja's backend source (`pkg/routes/api/v1/user_settings.go`,
    /// handler `UpdateGeneralUserSettings`) rather than a live instance's
    /// OpenAPI spec: `POST`, full-object replace. See `UserSettingsDTO`'s doc
    /// comment for why callers must read-modify-write.
    static func updateUserSettings(dto: UserSettingsDTO) throws -> Endpoint {
        try .encoding(path: "/api/v1/user/settings/general", method: .post, body: dto)
    }

    static func webhooks(projectID: Int, page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v1/projects/\(projectID)/webhooks",
            queryItems: page.map { [URLQueryItem(name: "page", value: String($0))] } ?? [],
        )
    }

    static func createWebhook(projectID: Int, dto: WebhookDTO) throws -> Endpoint {
        try .encoding(path: "/api/v1/projects/\(projectID)/webhooks", method: .put, body: dto)
    }

    static func updateWebhook(projectID: Int, webhookID: Int, dto: WebhookDTO) throws -> Endpoint {
        try .encoding(path: "/api/v1/projects/\(projectID)/webhooks/\(webhookID)", method: .post, body: dto)
    }

    static func deleteWebhook(projectID: Int, webhookID: Int) -> Endpoint {
        Endpoint(path: "/api/v1/projects/\(projectID)/webhooks/\(webhookID)", method: .delete)
    }

    static func webhookEvents() -> Endpoint {
        Endpoint(path: "/api/v1/webhooks/events")
    }

    static func userWebhooks(page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v1/user/settings/webhooks",
            queryItems: page.map { [URLQueryItem(name: "page", value: String($0))] } ?? [],
        )
    }

    static func createUserWebhook(dto: WebhookDTO) throws -> Endpoint {
        try .encoding(path: "/api/v1/user/settings/webhooks", method: .put, body: dto)
    }

    static func updateUserWebhook(webhookID: Int, dto: WebhookDTO) throws -> Endpoint {
        try .encoding(path: "/api/v1/user/settings/webhooks/\(webhookID)", method: .post, body: dto)
    }

    static func deleteUserWebhook(webhookID: Int) -> Endpoint {
        Endpoint(path: "/api/v1/user/settings/webhooks/\(webhookID)", method: .delete)
    }

    static func userWebhookEvents() -> Endpoint {
        Endpoint(path: "/api/v1/user/settings/webhooks/events")
    }

    static func filter(id: Int) -> Endpoint {
        Endpoint(path: "/api/v1/filters/\(id)")
    }

    /// Full overwrite - no PATCH on v1. See `SavedFilterDTO`'s doc comment for
    /// why the caller must round-trip `description`/`isFavorite` from a GET.
    static func updateFilter(id: Int, dto: SavedFilterDTO) throws -> Endpoint {
        try .encoding(path: "/api/v1/filters/\(id)", method: .post, body: dto)
    }

    static func deleteFilter(id: Int) -> Endpoint {
        Endpoint(path: "/api/v1/filters/\(id)", method: .delete)
            .succeeding(on: .savedFilterDoesNotExist)
    }
}

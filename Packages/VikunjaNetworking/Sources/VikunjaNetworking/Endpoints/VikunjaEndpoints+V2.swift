import Foundation
import VikunjaCore

/// v2 endpoint builders, added one resource at a time as each is migrated —
/// kept in a sibling file rather than growing `VikunjaEndpoints.swift` so a
/// resource's v1 and v2 paths stay easy to tell apart at a glance.
extension VikunjaEndpoints {
    /// Not used by any resource switch directly: `VikunjaCapabilityProvider
    /// .serverInfo()` only falls back to this from `/api/v1/info` on a 404,
    /// so this can never be the first call for an account. See its doc
    /// comment for why.
    static func infoV2() -> Endpoint {
        Endpoint(path: "/api/v2/info")
    }

    static func projectsV2(page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v2/projects",
            queryItems: page.map { [URLQueryItem(name: "page", value: String($0))] } ?? [],
        )
    }

    static func projectV2(id: Int) -> Endpoint {
        Endpoint(path: "/api/v2/projects/\(id)")
    }

    static func createProjectV2(dto: ProjectDTO) throws -> Endpoint {
        try .encoding(path: "/api/v2/projects", method: .post, body: dto)
    }

    static func updateProjectV2(id: Int, dto: ProjectDTO) throws -> Endpoint {
        try .encoding(path: "/api/v2/projects/\(id)", method: .put, body: dto)
    }

    static func deleteProjectV2(id: Int) -> Endpoint {
        Endpoint(path: "/api/v2/projects/\(id)", method: .delete)
    }

    static func commentsV2(taskID: Int, page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v2/tasks/\(taskID)/comments",
            queryItems: page.map { [URLQueryItem(name: "page", value: String($0))] } ?? [],
        )
    }

    static func commentV2(taskID: Int, commentID: Int) -> Endpoint {
        Endpoint(path: "/api/v2/tasks/\(taskID)/comments/\(commentID)")
    }

    static func createCommentV2(taskID: Int, text: String) throws -> Endpoint {
        try .encoding(
            path: "/api/v2/tasks/\(taskID)/comments",
            method: .post,
            body: CommentRequestDTO(comment: text),
        )
    }

    static func updateCommentV2(taskID: Int, commentID: Int, text: String) throws -> Endpoint {
        try .encoding(
            path: "/api/v2/tasks/\(taskID)/comments/\(commentID)",
            method: .put,
            body: CommentRequestDTO(comment: text),
        )
    }

    static func deleteCommentV2(taskID: Int, commentID: Int) -> Endpoint {
        Endpoint(path: "/api/v2/tasks/\(taskID)/comments/\(commentID)", method: .delete)
            .succeeding(on: .commentDoesNotExist)
    }

    static func labelsV2(page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v2/labels",
            queryItems: page.map { [URLQueryItem(name: "page", value: String($0))] } ?? [],
        )
    }

    static func createLabelV2(dto: LabelDTO) throws -> Endpoint {
        try .encoding(path: "/api/v2/labels", method: .post, body: dto)
    }

    static func updateLabelV2(id: Int, dto: LabelDTO) throws -> Endpoint {
        try .encoding(path: "/api/v2/labels/\(id)", method: .put, body: dto)
    }

    static func deleteLabelV2(id: Int) -> Endpoint {
        Endpoint(path: "/api/v2/labels/\(id)", method: .delete)
            .succeeding(on: .labelDoesNotExist)
    }

    static func addLabelToTaskV2(taskID: Int, labelID: Int) throws -> Endpoint {
        try .encoding(
            path: "/api/v2/tasks/\(taskID)/labels",
            method: .post,
            body: TaskLabelDTO(labelId: labelID),
        )
        .succeeding(on: .labelAlreadyOnTask)
    }

    static func removeLabelFromTaskV2(taskID: Int, labelID: Int) -> Endpoint {
        Endpoint(path: "/api/v2/tasks/\(taskID)/labels/\(labelID)", method: .delete)
    }

    static func createTaskRelationV2(taskID: Int, kind: RelationKind, otherTaskID: Int) throws -> Endpoint {
        try .encoding(
            path: "/api/v2/tasks/\(taskID)/relations",
            method: .post,
            body: CreateTaskRelationDTO(relationKind: kind.rawValue, otherTaskId: otherTaskID),
        )
        .succeeding(on: .relationAlreadyExists)
    }

    static func deleteTaskRelationV2(taskID: Int, kind: RelationKind, otherTaskID: Int) -> Endpoint {
        Endpoint(path: "/api/v2/tasks/\(taskID)/relations/\(kind.rawValue)/\(otherTaskID)", method: .delete)
            .succeeding(on: .relationDoesNotExist)
    }

    static func currentUserV2() -> Endpoint {
        Endpoint(path: "/api/v2/user")
    }

    /// Verified against Vikunja's backend source (`pkg/routes/api/v2/user_settings.go`,
    /// handler `userUpdateSettings`) rather than a live instance's OpenAPI
    /// spec: same `/user/settings/general` sub-path as v1, methods swapped
    /// to `PUT` the way every other v2 resource does. Full-object replace,
    /// same as v1 — see `UserSettingsDTO`'s doc comment.
    static func updateUserSettingsV2(dto: UserSettingsDTO) throws -> Endpoint {
        try .encoding(path: "/api/v2/user/settings/general", method: .put, body: dto)
    }

    static func tasksV2(projectID: Int, page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v2/projects/\(projectID)/tasks",
            queryItems: page.map { [URLQueryItem(name: "page", value: String($0))] } ?? [],
        )
    }

    static func taskV2(id: Int) -> Endpoint {
        Endpoint(path: "/api/v2/tasks/\(id)")
    }

    static func createTaskV2(projectID: Int, dto: TaskDTO) throws -> Endpoint {
        try .encoding(path: "/api/v2/projects/\(projectID)/tasks", method: .post, body: dto)
    }

    static func updateTaskV2(id: Int, dto: TaskDTO) throws -> Endpoint {
        try .encoding(path: "/api/v2/tasks/\(id)", method: .put, body: dto)
    }

    static func deleteTaskV2(id: Int) -> Endpoint {
        Endpoint(path: "/api/v2/tasks/\(id)", method: .delete)
    }

    static func updateTasksInBulkV2(dto: TaskBulkUpdateRequestDTO) throws -> Endpoint {
        try .encoding(path: "/api/v2/tasks/bulk", method: .put, body: dto)
    }

    static func searchTasksV2(query: String, page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v2/tasks",
            queryItems: [URLQueryItem(name: "q", value: query)]
                + (page.map { [URLQueryItem(name: "page", value: String($0))] } ?? []),
        )
    }

    static func taskAttachmentsV2(taskID: Int, page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v2/tasks/\(taskID)/attachments",
            queryItems: page.map { [URLQueryItem(name: "page", value: String($0))] } ?? [],
        )
    }

    static func uploadTaskAttachmentV2(taskID: Int, form: MultipartFormData) -> Endpoint {
        .multipart(path: "/api/v2/tasks/\(taskID)/attachments", method: .post, form: form)
    }

    static func downloadTaskAttachmentV2(
        taskID: Int,
        attachmentID: Int,
        previewSize: AttachmentPreviewSize?,
    ) -> Endpoint {
        let queryItems = previewSize.map { [URLQueryItem(name: "preview_size", value: $0.rawValue)] } ?? []
        return Endpoint(
            path: "/api/v2/tasks/\(taskID)/attachments/\(attachmentID)",
            queryItems: queryItems,
            timeoutInterval: Endpoint.attachmentTransferTimeout,
        )
    }

    static func deleteTaskAttachmentV2(taskID: Int, attachmentID: Int) -> Endpoint {
        Endpoint(path: "/api/v2/tasks/\(taskID)/attachments/\(attachmentID)", method: .delete)
    }

    /// Verified against a real instance with local auth enabled
    /// (`vikunjademo.sergiosuarez.dev/api/v2/openapi.json` — the instance
    /// used for every other v2 verification in this migration has local
    /// auth disabled, so its spec omits this path entirely; Vikunja's
    /// OpenAPI spec is generated per-instance from its enabled features).
    /// Same request/response shape as v1's `/api/v1/login`.
    static func loginV2(_ credentials: LoginCredentials) throws -> Endpoint {
        try .encoding(
            path: "/api/v2/login",
            method: .post,
            body: LoginRequestDTO(
                username: credentials.username,
                password: credentials.password,
                totpPasscode: credentials.totpPasscode,
                longToken: credentials.longToken,
            ),
        )
    }

    /// Same request/response shape as v1's OIDC callback, plus a new
    /// optional `totp_passcode` (2FA on an OIDC account) this app doesn't
    /// send yet — not a behavior change from v1, just an unused v2 addition.
    static func oidcCallbackV2(providerKey: String, code: String, scope: String, redirectURL: URL) throws -> Endpoint {
        try .encoding(
            path: "/api/v2/auth/openid/\(providerKey)/callback",
            method: .post,
            body: OIDCCallbackRequestDTO(code: code, scope: scope, redirectURL: redirectURL.absoluteString),
        )
    }

    /// Same request/response shape as v1's `oauthToken`; v2 adds an optional
    /// `$schema` key to the response, which decoding ignores.
    static func oauthTokenV2(code: String, request: OAuthAuthorizationRequest) throws -> Endpoint {
        try .encoding(
            path: "/api/v2/oauth/token",
            method: .post,
            body: OAuthTokenRequestDTO(code: code, request: request),
        )
    }

    /// Same request/response shape as v1's cookie-based refresh. Unlike
    /// `userTokenRenew()` (`/user/token`), which v2 narrows to link-share
    /// tokens only, this path keeps its v1 meaning in v2.
    static func userTokenRefreshV2(refreshToken: String) -> Endpoint {
        Endpoint(
            path: "/api/v2/user/token/refresh",
            method: .post,
            additionalHeaders: ["Cookie": "vikunja_refresh_token=\(refreshToken)"],
        )
    }

    /// Same behavior as v1's `logout`, but v2 drops the `/user` prefix.
    static func logoutV2(accessToken: String) -> Endpoint {
        Endpoint(
            path: "/api/v2/logout",
            method: .post,
            additionalHeaders: ["Authorization": "Bearer \(accessToken)"],
        )
    }

    /// Verified against a real instance's `/api/v2/openapi.json`: webhooks
    /// keep the exact same sub-paths as v1 (including `/user/settings/...`,
    /// not shortened to `/user/...` the way `currentUserV2()` was), just
    /// under the `/api/v2` prefix, with list responses wrapped in
    /// `PaginatedWebhook` and create/update swapping methods the same way
    /// every other v2 resource does (POST to create, PUT to update).
    static func webhooksV2(projectID: Int, page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v2/projects/\(projectID)/webhooks",
            queryItems: page.map { [URLQueryItem(name: "page", value: String($0))] } ?? [],
        )
    }

    static func createWebhookV2(projectID: Int, dto: WebhookDTO) throws -> Endpoint {
        try .encoding(path: "/api/v2/projects/\(projectID)/webhooks", method: .post, body: dto)
    }

    static func updateWebhookV2(projectID: Int, webhookID: Int, dto: WebhookDTO) throws -> Endpoint {
        try .encoding(path: "/api/v2/projects/\(projectID)/webhooks/\(webhookID)", method: .put, body: dto)
    }

    static func deleteWebhookV2(projectID: Int, webhookID: Int) -> Endpoint {
        Endpoint(path: "/api/v2/projects/\(projectID)/webhooks/\(webhookID)", method: .delete)
    }

    static func webhookEventsV2() -> Endpoint {
        Endpoint(path: "/api/v2/webhooks/events")
    }

    static func userWebhooksV2(page: Int? = nil) -> Endpoint {
        Endpoint(
            path: "/api/v2/user/settings/webhooks",
            queryItems: page.map { [URLQueryItem(name: "page", value: String($0))] } ?? [],
        )
    }

    static func createUserWebhookV2(dto: WebhookDTO) throws -> Endpoint {
        try .encoding(path: "/api/v2/user/settings/webhooks", method: .post, body: dto)
    }

    static func updateUserWebhookV2(webhookID: Int, dto: WebhookDTO) throws -> Endpoint {
        try .encoding(path: "/api/v2/user/settings/webhooks/\(webhookID)", method: .put, body: dto)
    }

    static func deleteUserWebhookV2(webhookID: Int) -> Endpoint {
        Endpoint(path: "/api/v2/user/settings/webhooks/\(webhookID)", method: .delete)
    }

    static func userWebhookEventsV2() -> Endpoint {
        Endpoint(path: "/api/v2/user/settings/webhooks/events")
    }

    static func filterV2(id: Int) -> Endpoint {
        Endpoint(path: "/api/v2/filters/\(id)")
    }

    /// `PATCH` with `application/merge-patch+json` (RFC 7396), not `PUT` -
    /// verified against a live v2.6.0 instance's OpenAPI spec, which exposes
    /// both on `/filters/{filter}`: `PUT` there replaces every field (same
    /// clobber risk as v1's `POST`), while `PATCH` merges only the keys sent,
    /// which is exactly what a title-only rename needs.
    static func renameFilterV2(id: Int, title: String) throws -> Endpoint {
        try .encoding(
            path: "/api/v2/filters/\(id)",
            method: .patch,
            body: SavedFilterTitlePatchDTO(title: title),
            contentType: "application/merge-patch+json",
        )
    }

    static func deleteFilterV2(id: Int) -> Endpoint {
        Endpoint(path: "/api/v2/filters/\(id)", method: .delete)
            .succeeding(on: .savedFilterDoesNotExist)
    }
}

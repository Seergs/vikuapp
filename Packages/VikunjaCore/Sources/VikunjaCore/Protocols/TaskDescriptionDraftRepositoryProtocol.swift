import Foundation

/// Pending editor content, kept locally until the user saves or discards it.
public struct TaskDescriptionDraft: Equatable, Sendable {
    public let revision: UUID
    public let originalHTML: String?
    public let updatedAt: Date
    /// A nil value represents clearing the description.
    public let html: String?

    public init(originalHTML: String?, html: String?, revision: UUID = UUID(), updatedAt: Date = .now) {
        self.revision = revision
        self.originalHTML = originalHTML
        self.html = html
        // Keep revision snapshots comparable after a round trip through SQLite.
        self.updatedAt = Date(timeIntervalSince1970: updatedAt.timeIntervalSince1970.rounded(.down))
    }

    /// Servers and editors write an empty description as a missing value, an
    /// empty string, or an empty paragraph. All of them become nil, so they
    /// compare as the same description.
    public static func canonicalHTML(_ html: String?) -> String? {
        html == "<p></p>" || html?.isEmpty == true ? nil : html
    }
}

public enum TaskDescriptionDraftError: Error, Equatable, Sendable {
    case draftChanged
    case descriptionChanged(currentHTML: String?)
}

/// Scoped to the active account. Local and remote aliases resolve to the same draft.
public protocol TaskDescriptionDraftRepositoryProtocol: Sendable {
    func descriptionDraft(for taskID: EntityID) async throws -> TaskDescriptionDraft?

    /// Creates, replaces, or removes a draft only if the previously read revision still matches.
    func replaceDescriptionDraft(
        _ draft: TaskDescriptionDraft?, previousRevision: UUID?, for taskID: EntityID,
    ) async throws

    /// Updates the task, enqueues its edit, and removes the exact draft in one local transaction.
    func saveDescriptionDraft(
        _ draft: TaskDescriptionDraft, replacing originalHTML: String?, for taskID: EntityID,
    ) async throws -> VikunjaTask
}

#if DEBUG
import Foundation
@testable import Tasks
import Testing
import VikunjaCore

@MainActor
struct DescriptionEditSessionTests {
    @Test
    func `the editor opens a stored draft directly and changes its note after a new write`() async throws {
        let repository = DraftRepository()
        let session = await openEditor(repository)
        let original = "<p><b>Original</b>  text</p>"
        #expect(session.document.html == original)
        #expect(session.draftStatus == nil)
        #expect(try await repository.descriptionDraft(for: 1) == nil)

        session.receive(.changed(documentID: session.document.id, html: "<p>First edit</p>"))
        session.receive(.changed(documentID: session.document.id, html: "<p>Latest draft</p>"))
        #expect(session.draftStatus == nil)
        try await session.flushDraft()
        #expect(session.draftStatus == .savedLocally)

        let reopened = makeSession(repository)
        await reopened.loadDraft()
        #expect(reopened.phase == .loadingEditor)
        let stored = try #require(await repository.descriptionDraft(for: 1))
        #expect(stored.html == "<p>Latest draft</p>")
        #expect(reopened.originalHTML == original)
        #expect(reopened.document.html == stored.html)
        #expect(reopened.draftStatus == .restored(stored.updatedAt))

        // Keeping the draft leaves its revision and date unchanged.
        try await reopened.flushDraft()
        #expect(try await repository.descriptionDraft(for: 1) == stored)

        reopened.receive(.ready(documentID: reopened.document.id))
        reopened.receive(.changed(documentID: reopened.document.id, html: "<p>Another edit</p>"))
        #expect(reopened.draftStatus == .restored(stored.updatedAt))
        try await reopened.flushDraft()
        #expect(reopened.draftStatus == .savedLocally)
    }

    @Test
    func `discard removes the draft and can reopen the latest saved description`() async throws {
        let repository = DraftRepository()
        let session = await openEditor(repository)
        session.receive(.changed(documentID: session.document.id, html: "<p>Draft</p>"))
        try await session.flushDraft()

        let reopened = makeSession(repository)
        await reopened.loadDraft()
        let originalDocumentID = reopened.document.id
        let editorInstanceID = reopened.editorInstanceID
        reopened.receive(.ready(documentID: originalDocumentID))
        try await reopened.discardDraft()
        let latest = "<p>Saved while editing</p>"
        reopened.openSavedDescription(latest)
        #expect(try await repository.descriptionDraft(for: 1) == nil)
        #expect(reopened.phase == .replacingDescription)
        #expect(reopened.editorInstanceID == editorInstanceID)
        reopened.receive(.ready(documentID: originalDocumentID))
        #expect(reopened.phase == .replacingDescription)
        reopened.receive(.ready(documentID: reopened.document.id))
        #expect(reopened.phase == .ready)
        #expect(reopened.originalHTML == latest)
        #expect(reopened.document.html == latest)
        #expect(reopened.draftStatus == nil)
    }

    @Test
    func `empty drafts clear the description and undoing restores the original`() async throws {
        let repository = DraftRepository()
        let session = await openEditor(repository)
        session.receive(.changed(documentID: session.document.id, html: "<p></p>"))
        try await session.flushDraft()
        let stored = try #require(await repository.descriptionDraft(for: 1))
        #expect(stored.html == nil)

        let original = try #require(session.originalHTML)
        session.receive(.changed(documentID: session.document.id, html: original))
        try await session.flushDraft()
        #expect(try await repository.descriptionDraft(for: 1) == nil)
    }

    @Test
    func `restarting the web editor preserves the draft and rejects stale events`() async {
        let repository = DraftRepository()
        let session = await openEditor(repository)
        let initialID = session.document.id
        session.receive(.changed(documentID: initialID, html: "<p>Draft</p>"))
        session.receive(.failed(documentID: initialID))
        #expect(session.phase == .editorUnavailable)

        session.retryEditor()
        session.receive(.changed(documentID: initialID, html: "<p>Stale</p>"))
        session.receive(.failed(documentID: initialID))
        session.receive(.ready(documentID: session.document.id))
        #expect(session.phase == .ready)
        #expect(session.document.html == "<p>Draft</p>")
        #expect(session.draft?.html == "<p>Draft</p>")
    }

    @Test
    func `failed writes retain draft content for foreground retry`() async throws {
        let repository = DraftRepository()
        let session = await openEditor(repository)
        await repository.setWriteError(.offline)
        session.receive(.changed(documentID: session.document.id, html: "<p>Draft</p>"))
        await #expect(throws: VikunjaError.offline) { try await session.flushDraft() }
        #expect(session.draft?.html == "<p>Draft</p>")
        #expect(session.draftWriteError != nil)

        await repository.setWriteError(nil)
        try await session.flushDraft()
        #expect(try await repository.descriptionDraft(for: 1)?.html == "<p>Draft</p>")
        #expect(session.draftWriteError == nil)
    }

    @Test
    func `an edit delivered during save becomes a new draft`() async throws {
        let repository = DraftRepository()
        let session = await openEditor(repository)
        let original = session.originalHTML
        let first = "<p>First revision</p>"
        let newer = "<p>Newer revision</p>"
        session.receive(.changed(documentID: session.document.id, html: first))

        let closed = try await session.save(replacing: original) { draft, expected in
            #expect(draft.html == first)
            #expect(expected == original)
            session.receive(.changed(documentID: session.document.id, html: newer))
            _ = try await repository.saveDescriptionDraft(draft, replacing: expected, for: session.taskID)
        }

        #expect(!closed)
        try await session.flushDraft()
        let draft = try #require(await repository.descriptionDraft(for: 1))
        #expect(draft.html == newer)
        #expect(draft.originalHTML == first)
    }

    private func makeSession(_ repository: DraftRepository) -> DescriptionEditSession {
        DescriptionEditSession(
            task: VikunjaTask(id: 1, title: "Task", description: "<p><b>Original</b>  text</p>", projectID: 1),
            repository: repository,
        )
    }

    private func openEditor(_ repository: DraftRepository) async -> DescriptionEditSession {
        let session = makeSession(repository)
        await session.loadDraft()
        session.receive(.ready(documentID: session.document.id))
        return session
    }
}

private actor DraftRepository: TaskDescriptionDraftRepositoryProtocol {
    private var stored: TaskDescriptionDraft?
    private var writeError: VikunjaError?

    func setWriteError(_ error: VikunjaError?) {
        writeError = error
    }

    func descriptionDraft(for _: EntityID) async throws -> TaskDescriptionDraft? {
        stored
    }

    func replaceDescriptionDraft(
        _ draft: TaskDescriptionDraft?, previousRevision: UUID?, for _: EntityID,
    ) async throws {
        if let writeError {
            throw writeError
        }
        guard stored?.revision == previousRevision else { throw TaskDescriptionDraftError.draftChanged }
        stored = draft
    }

    func saveDescriptionDraft(
        _ draft: TaskDescriptionDraft, replacing _: String?, for taskID: EntityID,
    ) async throws -> VikunjaTask {
        guard stored == draft else { throw TaskDescriptionDraftError.draftChanged }
        stored = nil
        return VikunjaTask(id: taskID, title: "Task", description: draft.html, projectID: 1)
    }
}
#endif

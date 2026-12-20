#if DEBUG
import Foundation
@testable import Tasks
import Testing
import VikunjaCore

@MainActor
struct DescriptionEditSessionTests {
    @Test
    func `pending editor changes are actionable before the local draft arrives`() async {
        let repository = DraftRepository()
        let session = await openEditor(repository)
        let documentID = session.document.id

        session.receive(.snapshotPending(documentID: UUID(), isPending: true))
        #expect(!session.hasEdits)

        session.receive(.snapshotPending(documentID: documentID, isPending: true))
        #expect(session.hasEdits)
        #expect(session.draft == nil)
        let flushedEarly = await session.flushDraft()
        #expect(!flushedEarly)

        session.receive(.changed(documentID: documentID, html: "<p>Latest</p>"))
        session.receive(.snapshotPending(documentID: documentID, isPending: false))
        let flushed = await session.flushDraft()
        #expect(flushed)
        #expect(session.draft?.html == "<p>Latest</p>")
    }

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
        #expect(session.draftStatus == .saving)
        #expect(await session.flushDraft())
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
        #expect(await reopened.flushDraft())
        #expect(try await repository.descriptionDraft(for: 1) == stored)

        reopened.receive(.ready(documentID: reopened.document.id))
        reopened.receive(.changed(documentID: reopened.document.id, html: "<p>Another edit</p>"))
        #expect(reopened.draftStatus == .saving)
        #expect(await reopened.flushDraft())
        #expect(reopened.draftStatus == .savedLocally)
    }

    @Test
    func `discard removes the draft and can reopen the latest saved description`() async throws {
        let repository = DraftRepository()
        let session = await openEditor(repository)
        session.receive(.changed(documentID: session.document.id, html: "<p>Draft</p>"))
        #expect(await session.flushDraft())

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
    func `discard preserves a newer draft revision from another editor`() async throws {
        let repository = DraftRepository()
        let initial = TaskDescriptionDraft(originalHTML: nil, html: "<p>Resumed draft</p>")
        try await repository.replaceDescriptionDraft(initial, previousRevision: nil, for: 1)
        let session = await openEditor(repository)
        let documentID = session.document.id

        let newer = TaskDescriptionDraft(originalHTML: nil, html: "<p>Newer draft</p>")
        try await repository.replaceDescriptionDraft(newer, previousRevision: initial.revision, for: 1)

        await #expect(throws: TaskDescriptionDraftError.draftChanged) {
            try await session.discardDraft()
        }
        #expect(session.draft == initial)
        #expect(session.document.id == documentID)
        #expect(session.document.html == initial.html)
        #expect(try await repository.descriptionDraft(for: 1) == newer)
    }

    @Test
    func `empty drafts clear the description and undoing restores the original`() async throws {
        let repository = DraftRepository()
        let session = await openEditor(repository)
        session.receive(.changed(documentID: session.document.id, html: "<p></p>"))
        #expect(await session.flushDraft())
        let stored = try #require(await repository.descriptionDraft(for: 1))
        #expect(stored.html == nil)

        let original = try #require(session.originalHTML)
        await repository.setWriteError(CocoaError(.fileWriteOutOfSpace))
        session.receive(.changed(documentID: session.document.id, html: original))
        #expect(session.draftStatus == .saving)
        #expect(await session.flushDraft() == false)
        #expect(session.draftStatus == .writeFailed)
        #expect(try await repository.descriptionDraft(for: 1) == stored)

        await repository.setWriteError(nil)
        #expect(await session.flushDraft())
        #expect(session.draftStatus == nil)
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
    func `a slow failed write never reports the previous revision as saved and retry persists the latest edit`() async throws {
        let repository = DraftRepository()
        let session = await openEditor(repository)
        let first = "<p>First revision</p>"
        let latest = "<p>Latest edit</p>"
        session.receive(.changed(documentID: session.document.id, html: first))
        #expect(await session.flushDraft())
        #expect(session.draftStatus == .savedLocally)

        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        await repository.beforeNextWrite {
            started.continuation.finish()
            for await _ in release.stream {}
        }
        await repository.setWriteError(CocoaError(.fileWriteOutOfSpace))
        session.receive(.changed(documentID: session.document.id, html: "<p>Second revision</p>"))
        for await _ in started.stream {}
        #expect(session.draftStatus == .saving)
        #expect(try await repository.descriptionDraft(for: 1)?.html == first)

        session.receive(.changed(documentID: session.document.id, html: latest))
        release.continuation.finish()
        #expect(await session.flushDraft() == false)
        #expect(session.draft?.html == latest)
        #expect(session.draftStatus == .writeFailed)
        let reopenedBeforeRetry = await openEditor(repository)
        #expect(reopenedBeforeRetry.document.html == first)

        await repository.setWriteError(nil)
        session.persistDraft()
        #expect(session.draftStatus == .saving)
        #expect(await session.flushDraft())
        #expect(session.draftStatus == .savedLocally)
        let reopenedAfterRetry = await openEditor(repository)
        #expect(reopenedAfterRetry.document.html == latest)
    }

    @Test
    func `undoing the first edit while it writes waits for draft removal`() async throws {
        let repository = DraftRepository()
        let session = await openEditor(repository)
        let original = try #require(session.originalHTML)
        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        await repository.beforeNextWrite {
            started.continuation.finish()
            for await _ in release.stream {}
        }

        session.receive(.changed(documentID: session.document.id, html: "<p>First edit</p>"))
        for await _ in started.stream {}
        session.receive(.changed(documentID: session.document.id, html: original))
        #expect(session.draftStatus == .saving)
        #expect(session.hasDraftToRemove)

        release.continuation.finish()
        #expect(await session.flushDraft())
        #expect(session.draftStatus == nil)
        #expect(!session.hasDraftToRemove)
        #expect(try await repository.descriptionDraft(for: 1) == nil)
    }

    @Test
    func `a concurrent draft change is shown as a conflict and preserves both edits`() async throws {
        let repository = DraftRepository()
        let session = await openEditor(repository)
        let otherDraft = TaskDescriptionDraft(originalHTML: session.originalHTML, html: "<p>Other draft</p>")
        try await repository.replaceDescriptionDraft(otherDraft, previousRevision: nil, for: 1)

        let latest = "<p>Latest edit</p>"
        session.receive(.changed(documentID: session.document.id, html: latest))
        #expect(await session.flushDraft() == false)
        #expect(session.draftStatus == .writeConflict)
        #expect(session.draft?.html == latest)
        #expect(try await repository.descriptionDraft(for: 1) == otherDraft)
    }

    @Test
    func `an edit delivered during save becomes a new draft`() async throws {
        let repository = DraftRepository()
        let session = await openEditor(repository)
        let original = session.originalHTML
        let first = "<p>First revision</p>"
        let newer = "<p>Newer revision</p>"
        session.receive(.changed(documentID: session.document.id, html: first))

        let outcome = try await session.save(replacing: original) { draft, expected in
            #expect(draft.html == first)
            #expect(expected == original)
            session.receive(.changed(documentID: session.document.id, html: newer))
            _ = try await repository.saveDescriptionDraft(draft, replacing: expected, for: session.taskID)
        }

        #expect(outcome == .saved(shouldClose: false))
        #expect(await session.flushDraft())
        let draft = try #require(await repository.descriptionDraft(for: 1))
        #expect(draft.html == newer)
        #expect(draft.originalHTML == first)
    }

    @Test
    func `save reports a failed draft write and lets the same edit be retried`() async throws {
        let repository = DraftRepository()
        let session = await openEditor(repository)
        let original = session.originalHTML
        let html = "<p>Edited description</p>"

        let unchanged = try await session.save(replacing: original) { _, _ in
            Issue.record("An unchanged description should not be committed.")
        }
        #expect(unchanged == .unchanged)

        await repository.setWriteError(CocoaError(.fileWriteOutOfSpace))
        session.receive(.changed(documentID: session.document.id, html: html))
        let failed = try await session.save(replacing: original) { _, _ in
            Issue.record("An unavailable draft should not be committed.")
        }
        #expect(failed == .draftNotSaved)
        #expect(session.draft?.html == html)

        await repository.setWriteError(nil)
        let saved = try await session.save(replacing: original) { draft, expected in
            _ = try await repository.saveDescriptionDraft(draft, replacing: expected, for: session.taskID)
        }
        #expect(saved == .saved(shouldClose: true))
        #expect(session.originalHTML == html)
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
    private var writeError: CocoaError?
    private var nextWriteHook: (@Sendable () async -> Void)?

    func setWriteError(_ error: CocoaError?) {
        writeError = error
    }

    func beforeNextWrite(_ hook: @escaping @Sendable () async -> Void) {
        nextWriteHook = hook
    }

    func descriptionDraft(for _: EntityID) async throws -> TaskDescriptionDraft? {
        stored
    }

    func replaceDescriptionDraft(
        _ draft: TaskDescriptionDraft?, previousRevision: UUID?, for _: EntityID,
    ) async throws {
        if let hook = nextWriteHook {
            nextWriteHook = nil
            await hook()
        }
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

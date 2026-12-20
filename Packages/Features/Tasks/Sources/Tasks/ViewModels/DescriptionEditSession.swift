#if DEBUG
import Foundation
import Observation
import VikunjaCore
import VikuRichTextEditor

/// Owns one editor presentation and serializes writes to its local draft.
@MainActor
@Observable
final class DescriptionEditSession: Identifiable {
    enum Phase {
        case checkingDraft
        case draftUnavailable
        case loadingEditor
        case replacingDescription
        case ready
        case editorUnavailable
    }

    enum DraftStatus: Equatable {
        case restored(Date)
        case savedLocally
        case saving
        case writeFailed
        case writeConflict
    }

    enum SaveOutcome: Equatable {
        case draftNotSaved
        case unchanged
        case saved(shouldClose: Bool)
    }

    let id = UUID()
    let taskID: EntityID
    private let repository: TaskDescriptionDraftRepositoryProtocol
    private(set) var originalHTML: String?
    private(set) var editorInstanceID = UUID()
    private(set) var document: RichTextEditor.Document
    private(set) var phase: Phase = .checkingDraft
    private(set) var focusesEmptyDescription = false
    private(set) var draft: TaskDescriptionDraft?
    private(set) var hasPendingSnapshot = false

    var hasEdits: Bool {
        draft != nil || hasPendingSnapshot
    }

    private var draftWriteFailure: DraftStatus?
    private var storedDraft: TaskDescriptionDraft?
    private var restoredRevision: UUID?
    private var draftWriter: Task<Void, Never>?
    @ObservationIgnored private var isSaving = false
    @ObservationIgnored private var isDiscarding = false

    init(task: VikunjaTask, repository: TaskDescriptionDraftRepositoryProtocol) {
        self.taskID = task.id
        self.repository = repository
        self.originalHTML = task.description
        self.document = RichTextEditor.Document(html: task.description ?? "")
    }

    var draftStatus: DraftStatus? {
        guard draft?.revision == storedDraft?.revision, draftWriter == nil else {
            return draftWriteFailure ?? .saving
        }
        guard let storedDraft else { return nil }
        return storedDraft.revision == restoredRevision ? .restored(storedDraft.updatedAt) : .savedLocally
    }

    var hasDraftToRemove: Bool {
        draft != nil || storedDraft != nil || draftWriter != nil
    }

    func loadDraft() async {
        guard phase == .checkingDraft || phase == .draftUnavailable else { return }
        phase = .checkingDraft
        do {
            let saved = try await repository.descriptionDraft(for: taskID)
            guard !Task.isCancelled else { return }
            if let saved {
                storedDraft = saved
                draft = saved
                restoredRevision = saved.revision
                openDescription(saved.html, originalHTML: saved.originalHTML)
            } else {
                focusesEmptyDescription = true
                phase = .loadingEditor
            }
        } catch {
            if !Task.isCancelled {
                phase = .draftUnavailable
            }
        }
    }

    func openSavedDescription(_ html: String?) {
        focusesEmptyDescription = false
        let replacesVisibleDescription = phase == .ready
        if phase == .editorUnavailable {
            editorInstanceID = UUID()
        }
        openDescription(html, originalHTML: html)
        if replacesVisibleDescription {
            phase = .replacingDescription
        }
    }

    private func openDescription(_ html: String?, originalHTML: String?) {
        self.originalHTML = originalHTML
        hasPendingSnapshot = false
        document = RichTextEditor.Document(html: html ?? "")
        phase = .loadingEditor
    }

    func discardDraft() async throws {
        isDiscarding = true
        defer { isDiscarding = false }
        await draftWriter?.value
        if let storedDraft {
            try await repository.replaceDescriptionDraft(nil, previousRevision: storedDraft.revision, for: taskID)
        }
        storedDraft = nil
        draft = nil
        draftWriteFailure = nil
        restoredRevision = nil
    }

    func receive(_ event: RichTextEditor.Event) {
        switch event {
        case let .ready(documentID)
            where documentID == document.id && (phase == .loadingEditor || phase == .replacingDescription):
            phase = .ready
        case let .snapshotPending(documentID, isPending) where documentID == document.id && phase == .ready:
            hasPendingSnapshot = isPending
        case let .changed(documentID, html) where documentID == document.id && phase == .ready && !isDiscarding:
            updateDraft(canonicalHTML(html))
            persistDraft()
        case let .failed(documentID) where documentID == document.id:
            hasPendingSnapshot = false
            phase = .editorUnavailable
        default:
            break
        }
    }

    func retryEditor() {
        editorInstanceID = UUID()
        document = RichTextEditor.Document(html: (draft.map(\.html) ?? originalHTML) ?? "")
        phase = .loadingEditor
    }

    func persistDraft() {
        let canWriteDraft = phase == .loadingEditor || phase == .ready || phase == .editorUnavailable
        guard canWriteDraft, draftWriter == nil, !isSaving, !isDiscarding else { return }
        draftWriteFailure = nil
        guard draft != storedDraft else { return }
        draftWriter = Task {
            defer { draftWriter = nil }
            while draft != storedDraft {
                let next = draft
                do {
                    try await repository.replaceDescriptionDraft(
                        next, previousRevision: storedDraft?.revision, for: taskID,
                    )
                    storedDraft = next
                } catch TaskDescriptionDraftError.draftChanged {
                    draftWriteFailure = .writeConflict
                    return
                } catch {
                    draftWriteFailure = .writeFailed
                    return
                }
            }
        }
    }

    func flushDraft() async -> Bool {
        persistDraft()
        while let writer = draftWriter {
            await writer.value
        }
        return !hasPendingSnapshot && draft == storedDraft
    }

    /// Save waits for the current revision. Events delivered during the commit
    /// become a new draft against the description that just committed.
    func save(
        replacing expectedHTML: String?, commit: (TaskDescriptionDraft, String?) async throws -> Void,
    ) async throws -> SaveOutcome {
        let flushed = await flushDraft()
        try Task.checkCancellation()
        guard flushed else { return .draftNotSaved }
        guard let saved = draft else { return .unchanged }

        isSaving = true
        defer {
            isSaving = false
            persistDraft()
        }
        try await commit(saved, expectedHTML)
        let latestHTML = draft.map(\.html) ?? originalHTML
        storedDraft = nil
        draft = nil
        originalHTML = saved.html
        updateDraft(latestHTML)
        return .saved(shouldClose: draft == nil)
    }

    private func updateDraft(_ html: String?) {
        guard canonicalHTML(originalHTML) != html else {
            draft = nil
            return
        }
        if draft == nil || draft?.html != html {
            draft = TaskDescriptionDraft(originalHTML: originalHTML, html: html)
        }
    }

    private func canonicalHTML(_ html: String?) -> String? {
        html == "<p></p>" || html?.isEmpty == true ? nil : html
    }
}
#endif

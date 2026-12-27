import Foundation
import Observation
import VikunjaCore

/// Drives the comment conflict sheet: shows the locally known conflict at
/// once, checks the server in the background, and keeps one version. A comment
/// deleted on the server offers copying or discarding the person's text.
@MainActor
@Observable
public final class CommentConflictResolutionViewModel {
    public enum Phase: Equatable {
        case loading
        case ready(TaskCommentConflict)
        /// The conflict is settled or gone; the sheet closes.
        case finished
        case failure(String)
    }

    public private(set) var phase: Phase = .loading
    private(set) var serverCheck: ConflictServerCheck = .checking
    public private(set) var choice: TaskConflictSide?
    public private(set) var isSaving = false

    private let operationID: Int64
    private let resolver: TaskCommentConflictResolving
    private let toastPresenter: ToastPresenting

    public init(operationID: Int64, resolver: TaskCommentConflictResolving, toastPresenter: ToastPresenting) {
        self.operationID = operationID
        self.resolver = resolver
        self.toastPresenter = toastPresenter
    }

    public var conflict: TaskCommentConflict? {
        if case let .ready(conflict) = phase {
            return conflict
        }
        return nil
    }

    public var canSave: Bool {
        guard let conflict else { return false }
        return !isSaving && choice != nil && conflict.server != .deleted
    }

    public func load() async {
        do {
            guard let cached = try await resolver.conflict(operationID: operationID) else {
                finishResolved()
                return
            }
            phase = .ready(cached)
        } catch {
            phase = .failure(Self.message(for: error))
            return
        }
        await checkServer()
    }

    public func choose(_ side: TaskConflictSide) {
        guard let conflict, conflict.server != .deleted, !isSaving else { return }
        choice = side
    }

    public func save() async {
        guard canSave, let choice else { return }
        await resolve(keeping: choice, message: String(localized: "Conflict resolved", bundle: .module))
    }

    /// Drops the text of a comment the server deleted.
    public func discardText() async {
        guard conflict?.server == .deleted, !isSaving else { return }
        await resolve(keeping: .server, message: String(localized: "Text discarded", bundle: .module))
    }

    func confirmCopied() {
        toastPresenter.show(String(localized: "Text copied", bundle: .module), style: .success)
    }

    private func resolve(keeping side: TaskConflictSide, message: String) async {
        guard let conflict else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            if let changed = try await resolver.resolveConflict(
                operationID: operationID, seen: conflict, keeping: side,
            ) {
                show(changed, replacing: conflict)
                toastPresenter.show(
                    String(localized: "The server version changed. Review the conflict again.", bundle: .module),
                    style: .info,
                )
            } else {
                finish(message: message, style: .success)
            }
        } catch is TaskConflictTargetUnavailable {
            finishUnavailable()
        } catch {
            toastPresenter.show(Self.message(for: error), style: .error)
        }
    }

    private func checkServer() async {
        serverCheck = .checking
        do {
            let refreshed = try await resolver.refreshConflict(operationID: operationID)
            guard !Task.isCancelled else { return }
            serverCheck = .current
            // A choice being saved is checked against the stored conflict.
            guard !isSaving, let shown = conflict else { return }
            guard let refreshed else {
                finishResolved()
                return
            }
            show(refreshed, replacing: shown)
        } catch is TaskConflictTargetUnavailable {
            guard phase != .finished else { return }
            finishUnavailable()
        } catch VikunjaError.offline {
            serverCheck = .offline
        } catch {
            serverCheck = Task.isCancelled ? serverCheck : .failed
        }
    }

    /// Keeps the choice only while both versions are the ones it was made on.
    private func show(_ updated: TaskCommentConflict, replacing previous: TaskCommentConflict) {
        if updated.local != previous.local || updated.server != previous.server {
            choice = nil
        }
        phase = .ready(updated)
    }

    private static func message(for error: Error) -> String {
        (error as? VikunjaError)?.displayMessage ?? error.localizedDescription
    }

    private func finishResolved() {
        finish(message: String(localized: "This conflict was already resolved.", bundle: .module))
    }

    private func finishUnavailable() {
        finish(message: String(
            localized: "The task is no longer available. Review your saved changes in Pending Sync.",
            bundle: .module,
        ))
    }

    private func finish(message: String, style: ToastStyle = .info) {
        phase = .finished
        toastPresenter.show(message, style: style)
    }
}

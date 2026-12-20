import Foundation
import Observation
import VikunjaCore

/// Drives the conflict resolution sheet: shows the locally known conflict at
/// once, checks the server in the background, and applies one choice per
/// conflicting field. Works offline against the last known server version.
@MainActor
@Observable
public final class TaskConflictResolutionViewModel {
    public enum Phase: Equatable {
        case loading
        case ready(TaskConflict)
        /// The conflict is settled or gone; the sheet closes.
        case finished
        case failure(String)
    }

    /// Whether the shown server version is the latest one.
    public enum ServerCheck: Equatable {
        case checking
        case current
        case offline
        case failed
    }

    public private(set) var phase: Phase = .loading
    public private(set) var serverCheck: ServerCheck = .checking
    public private(set) var choices: [TaskConflictField: TaskConflictSide] = [:]
    public private(set) var isSaving = false

    private let operationID: Int64
    private let resolver: TaskConflictResolving
    private let toastPresenter: ToastPresenting

    public init(operationID: Int64, resolver: TaskConflictResolving, toastPresenter: ToastPresenting) {
        self.operationID = operationID
        self.resolver = resolver
        self.toastPresenter = toastPresenter
    }

    public var conflict: TaskConflict? {
        if case let .ready(conflict) = phase {
            return conflict
        }
        return nil
    }

    public var canSave: Bool {
        guard let conflict, !isSaving else { return false }
        return conflict.conflictingFields.allSatisfy { choices[$0] != nil }
    }

    public func load() async {
        do {
            guard let cached = try await resolver.conflict(operationID: operationID) else {
                finish(message: String(localized: "This conflict was already resolved.", bundle: .module))
                return
            }
            phase = .ready(cached)
        } catch {
            phase = .failure(Self.message(for: error))
            return
        }
        await checkServer()
    }

    public func choose(_ side: TaskConflictSide, for field: TaskConflictField) {
        guard conflict?.conflictingFields.contains(field) == true, !isSaving else { return }
        choices[field] = side
    }

    public func chooseAll(_ side: TaskConflictSide) {
        guard let conflict, !isSaving else { return }
        for field in conflict.conflictingFields {
            choices[field] = side
        }
    }

    public func save() async {
        guard canSave, let conflict else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            if let changed = try await resolver.resolveConflict(
                operationID: operationID, seen: conflict, choices: choices,
            ) {
                show(changed, replacing: conflict)
                toastPresenter.show(
                    String(localized: "The server version changed. Review the conflict again.", bundle: .module),
                    style: .info,
                )
            } else {
                finish(message: String(localized: "Conflict resolved", bundle: .module), style: .success)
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
            guard let refreshed else {
                finish(message: String(localized: "This conflict was already resolved.", bundle: .module))
                return
            }
            if let shown = conflict, !isSaving {
                show(refreshed, replacing: shown)
            }
        } catch is TaskConflictTargetUnavailable {
            finishUnavailable()
        } catch VikunjaError.offline {
            serverCheck = .offline
        } catch {
            serverCheck = Task.isCancelled ? serverCheck : .failed
        }
    }

    /// Keeps a choice only while the field still conflicts with the same
    /// values the person decided on.
    private func show(_ updated: TaskConflict, replacing previous: TaskConflict) {
        choices = choices.filter { field, _ in
            updated.change(for: field) == .conflict
                && updated.local.hasSameValue(for: field, as: previous.local)
                && updated.server.hasSameValue(for: field, as: previous.server)
        }
        phase = .ready(updated)
    }

    private static func message(for error: Error) -> String {
        (error as? VikunjaError)?.displayMessage ?? error.localizedDescription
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

private extension TaskConflictValues {
    /// Whether `field` holds the same value in both versions.
    func hasSameValue(for field: TaskConflictField, as other: Self) -> Bool {
        switch field {
        case .title: title == other.title
        case .description: description == other.description
        case .isDone: isDone == other.isDone
        case .dueDate: dueDate == other.dueDate
        case .priority: priority == other.priority
        case .project: project == other.project
        case .reminders: reminders == other.reminders
        }
    }
}

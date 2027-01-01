import Foundation

/// The optimistic-with-rollback task mutations every task-list screen needs —
/// toggling completion, deleting, moving to another project — with the toast
/// wording and haptic policy in one place instead of copied onto each list
/// view model (Today, Calendar, the project overview, Search).
///
/// The view model owns its list; this only performs the request and reports
/// what the list should show afterwards. It never touches the list itself, so
/// it works the same whether the caller keeps a plain `[VikunjaTask]` or a
/// list wrapped in a load-state enum.
@MainActor
public struct TaskListMutator {
    /// Turns an error from a failed mutation into user-facing toast copy.
    /// Injected because each feature phrases `VikunjaError` its own way
    /// (`VikunjaError+DisplayMessage`), and that wording is deliberately kept
    /// per-feature rather than shared.
    public typealias ErrorMessageProvider = @Sendable (Error) -> String

    private let repository: TaskRepositoryProtocol
    private let toastPresenter: ToastPresenting
    private let hapticPresenter: HapticFeedbackPresenting
    private let errorMessage: ErrorMessageProvider

    public init(
        repository: TaskRepositoryProtocol,
        toastPresenter: ToastPresenting,
        hapticPresenter: HapticFeedbackPresenting = NoopHapticFeedback(),
        errorMessage: @escaping ErrorMessageProvider = { $0.localizedDescription },
    ) {
        self.repository = repository
        self.toastPresenter = toastPresenter
        self.hapticPresenter = hapticPresenter
        self.errorMessage = errorMessage
    }

    /// Persists a completion flip the caller has already applied optimistically.
    /// Plays a success haptic when the task is now done, and returns the task
    /// the list should show: the server's copy on success, `original` on
    /// failure. Capacity rejections explain the rollback with an error toast;
    /// other failures keep the existing silent rollback behavior.
    public func persistToggleDone(
        flipped: VikunjaTask,
        original: VikunjaTask,
    ) async -> VikunjaTask {
        do {
            let updated = try await repository.update(flipped)
            if !original.isDone, updated.isDone {
                hapticPresenter.play(.success)
            }
            return updated
        } catch {
            if let error = error as? VikunjaError, error.isBucketCapacityError {
                toastPresenter.show(error.completionFailureMessage(isDone: flipped.isDone), style: .error)
            }
            return original
        }
    }

    /// Persists a priority change the caller has already applied
    /// optimistically. Returns the task the list should show: the server's
    /// copy on success, `original` on failure - a silent rollback, mirroring
    /// `persistToggleDone`.
    public func persistSetPriority(
        updated: VikunjaTask,
        original: VikunjaTask,
    ) async -> VikunjaTask {
        do {
            return try await repository.update(updated)
        } catch {
            return original
        }
    }

    /// Persists a due-date change (set or cleared) the caller has already
    /// applied optimistically. Returns the task the list should show: the
    /// server's copy on success, `original` on failure - a silent rollback,
    /// mirroring `persistSetPriority`.
    public func persistSetDueDate(
        updated: VikunjaTask,
        original: VikunjaTask,
    ) async -> VikunjaTask {
        do {
            return try await repository.update(updated)
        } catch {
            return original
        }
    }

    /// Adds or removes a label from `updated` (which the caller has already
    /// applied optimistically) via `labelRepository`'s dedicated add/remove
    /// endpoints - task labels are read-only through the plain task update
    /// endpoint (see `VikunjaTaskRepositoryV2`), unlike priority/due date, so
    /// this takes the label repository explicitly rather than going through
    /// `repository.update(_:)`. Returns the task the list should show:
    /// `updated` on success, `original` on failure - a silent rollback,
    /// mirroring `persistSetDueDate`.
    public func persistToggleLabel(
        updated: VikunjaTask,
        original: VikunjaTask,
        label: Label,
        isAdding: Bool,
        labelRepository: LabelRepositoryProtocol,
    ) async -> VikunjaTask {
        do {
            if isAdding {
                try await labelRepository.addLabel(label.id, toTask: updated.id)
            } else {
                try await labelRepository.removeLabel(label.id, fromTask: updated.id)
            }
            return updated
        } catch {
            return original
        }
    }

    /// Persists the relation the caller has already added to `updated`
    /// locally via `relationRepository`'s dedicated endpoint. Returns the task
    /// the list should show: `updated` on success, `original` on failure -
    /// a rollback with an error toast, mirroring `persistToggleLabel`.
    public func persistAddRelation(
        _ relation: TaskRelation,
        kind: RelationKind,
        updated: VikunjaTask,
        original: VikunjaTask,
        relationRepository: TaskRelationRepositoryProtocol,
    ) async -> VikunjaTask {
        do {
            try await relationRepository.addRelation(kind: kind, otherTaskID: relation.id, toTask: updated.id)
            toastPresenter.show(String(localized: "Relation added", bundle: .module), style: .success)
            return updated
        } catch {
            toastPresenter.show(errorMessage(error), style: .error)
            return original
        }
    }

    /// Deletes `task`. Returns `true` (with a success toast) when the caller
    /// should drop it from the list, `false` (with an error toast) when the
    /// request failed and the row should stay.
    public func delete(_ task: VikunjaTask, showsFeedback: Bool = true) async -> Bool {
        do {
            try await repository.delete(id: task.id)
            if showsFeedback {
                toastPresenter.show(String(localized: "Task deleted", bundle: .module), style: .success)
            }
            return true
        } catch {
            if showsFeedback {
                toastPresenter.show(errorMessage(error), style: .error)
            }
            return false
        }
    }

    /// Moves `task` to `destination` and offers to open the saved task.
    /// Returns whether the caller should drop the original row.
    public func move(_ task: VikunjaTask, to destination: Project) async -> Bool {
        guard !Task.isCancelled else { return false }
        guard destination.id.remoteValue != nil else {
            toastPresenter.show(errorMessage(VikunjaError.notFound), style: .error)
            return false
        }
        var updated = task
        updated.projectID = destination.id
        do {
            let moved = try await repository.update(updated)
            toastPresenter.show(
                String(localized: "Task moved to \(destination.title)", bundle: .module),
                style: .success,
                action: .taskDetail(moved, destination),
            )
            return true
        } catch is CancellationError {
            return false
        } catch {
            toastPresenter.show(errorMessage(error), style: .error)
            return false
        }
    }
}

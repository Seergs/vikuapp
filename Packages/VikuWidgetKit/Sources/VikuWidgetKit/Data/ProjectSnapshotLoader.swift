import Foundation
import VikunjaCore
import VikunjaPersistence

struct ProjectSnapshotLoader: Sendable {
    let accountStore: any AccountStoreProtocol
    let localSnapshotProvider: any WidgetLocalTaskSnapshotProviding
    let fetchProjects: @Sendable (UUID) async throws -> [Project]
    var now: @Sendable () -> Date = { Date() }
    var synchronize: (@Sendable (UUID) async throws -> Void)?

    /// Widget configuration reads the local project catalog, without loading
    /// the account's tasks or performing network work.
    func choices(accountIDs: Set<UUID>? = nil) async throws -> [ProjectWidgetChoice] {
        let accounts = try await accountStore.fetchAccounts()
        var choices: [ProjectWidgetChoice] = []
        for account in accounts where accountIDs?.contains(account.id) ?? true {
            // An unreadable cache for one connection should not hide the other connections.
            guard let projects = try? await fetchProjects(account.id) else { continue }
            choices += projects.compactMap { ProjectWidgetChoice(project: $0, account: account) }
        }
        return choices.sorted {
            let accountOrder = $0.accountName.localizedStandardCompare($1.accountName)
            if accountOrder != .orderedSame {
                return accountOrder == .orderedAscending
            }
            let projectOrder = $0.projectName.localizedStandardCompare($1.projectName)
            if projectOrder != .orderedSame {
                return projectOrder == .orderedAscending
            }
            return $0.selection.id < $1.selection.id
        }
    }

    func loadState(for selection: ProjectWidgetSelection?, allowSync: Bool) async -> ProjectWidgetState {
        guard let selection else { return .selectProject }
        do {
            var accounts = try await accountStore.fetchAccounts()
            guard var account = accounts.first(where: { $0.id == selection.accountID }) else { return .accountRemoved }
            var snapshot = await localSnapshotProvider.loadSnapshot(accountID: selection.accountID)
            var syncFailed = false
            if !isRecent(snapshot?.lastPulledAt, at: now()), allowSync, let synchronize, !Task.isCancelled {
                do {
                    try await synchronize(selection.accountID)
                } catch {
                    syncFailed = !(error is CancellationError)
                }
                accounts = try await accountStore.fetchAccounts()
                guard let currentAccount = accounts.first(where: { $0.id == selection.accountID }) else {
                    return .accountRemoved
                }
                account = currentAccount
                snapshot = await localSnapshotProvider.loadSnapshot(accountID: selection.accountID)
            }

            let projects = try await fetchProjects(selection.accountID)
            let project = projects.first { $0.id == .remote(selection.projectID) }
            if project?.isArchived == true || (project == nil && snapshot?.lastPulledAt != nil) {
                return .projectUnavailable
            }
            let awaitingSync: ProjectWidgetState = account.needsReauthentication ? .needsAuth : .waitingForSync
            guard let project, let snapshot else { return awaitingSync }
            let date = now()
            var content = ProjectWidgetContent.make(
                selection: selection, project: project, snapshot: snapshot, now: date,
                isStale: syncFailed || !isRecent(snapshot.lastPulledAt, at: date),
            )
            if content.tasks.isEmpty, snapshot.lastPulledAt == nil {
                return awaitingSync
            }
            content.connectionName = accounts.count > 1 ? account.displayName : nil
            return .content(content)
        } catch {
            return .unavailable
        }
    }

    private func isRecent(_ lastPulledAt: Date?, at date: Date) -> Bool {
        guard let lastPulledAt, lastPulledAt <= date else { return false }
        return date.timeIntervalSince(lastPulledAt) < VikuWidgetConfig.refreshInterval
    }
}

import Foundation
import VikunjaCore
import VikunjaPersistence

/// Builds the Calendar widget exclusively from the shared local database.
/// An optional bounded refresh merges server data through the normal sync
/// engine first; its raw responses never bypass pending local intent.
public struct CalendarSnapshotLoader: Sendable {
    private let accountStore: AccountStoreProtocol
    private let localSnapshotProvider: any WidgetLocalTaskSnapshotProviding
    private let taskLimit: Int
    private let now: @Sendable () -> Date
    private let synchronize: (@Sendable (UUID) async throws -> Void)?

    public init(
        accountStore: AccountStoreProtocol,
        localSnapshotProvider: any WidgetLocalTaskSnapshotProviding,
        taskLimit: Int = VikuWidgetConfig.calendarTaskLimit,
        now: @escaping @Sendable () -> Date = { Date() },
        synchronize: (@Sendable (UUID) async throws -> Void)? = nil,
    ) {
        self.accountStore = accountStore
        self.localSnapshotProvider = localSnapshotProvider
        self.taskLimit = taskLimit
        self.now = now
        self.synchronize = synchronize
    }

    public func loadState(accountID: UUID? = nil) async -> CalendarWidgetState {
        await load(accountID: accountID, allowSync: true) ?? .unavailable
    }

    /// No networking, including widget gallery previews and the app icon badge.
    public func loadLocalState(accountID: UUID? = nil) async -> CalendarWidgetState? {
        await load(accountID: accountID, allowSync: false)
    }

    private func load(accountID: UUID?, allowSync: Bool) async -> CalendarWidgetState? {
        do {
            guard var connection = try await WidgetConnection.resolve(accountID, in: accountStore) else {
                return .accountRemoved
            }
            // Without an account, the local store would fall back to whatever
            // a removed connection left behind.
            guard !connection.isDisconnected else { return .notConnected }
            var snapshot = await localSnapshotProvider.loadSnapshot(accountID: connection.account?.id)
            var failed = false
            var needsAuth = connection.account?.needsReauthentication == true
            if allowSync, let account = connection.account, let synchronize, !Task.isCancelled,
               !isRecent(snapshot?.lastPulledAt) {
                do { try await synchronize(account.id) } catch {
                    failed = !(error is CancellationError)
                    needsAuth = needsAuth || WidgetConnection.isAuthFailure(error)
                }
                if let accountID {
                    guard let current = try await WidgetConnection.resolve(accountID, in: accountStore) else {
                        return .accountRemoved
                    }
                    connection = current
                }
                snapshot = await localSnapshotProvider.loadSnapshot(accountID: account.id)
            }
            if let snapshot {
                return contentState(snapshot: snapshot, connection: connection, forceStale: failed)
            }
            if !allowSync {
                return nil
            }
            if connection.account == nil {
                return .notConnected
            }
            return needsAuth ? .needsAuth : .unavailable
        } catch {
            return .unavailable
        }
    }

    private func isRecent(_ lastPulledAt: Date?) -> Bool {
        guard let lastPulledAt else { return false }
        let age = now().timeIntervalSince(lastPulledAt)
        return age >= 0 && age < VikuWidgetConfig.refreshInterval
    }

    private func contentState(
        snapshot: LocalTaskSnapshot, connection: WidgetConnection, forceStale: Bool,
    ) -> CalendarWidgetState {
        let projectsByID = Dictionary(
            uniqueKeysWithValues: snapshot.projects.map { ($0.id, $0) },
        )
        let month = CalendarMonth(containing: now(), tasks: snapshot.tasks, now: now())
        var content = CalendarWidgetContent.make(
            month: month,
            projectsByID: projectsByID,
            accountName: connection.account?.displayName ?? "",
            accountID: connection.account?.id.uuidString ?? "",
            now: now(),
            taskLimit: taskLimit,
        )
        let age = now().timeIntervalSince(snapshot.lastPulledAt ?? now())
        content.showsConnectionName = connection.showsName
        content.hasPendingChanges = snapshot.hasPendingChanges
        content.isStale = forceStale || snapshot.lastPulledAt == nil || age > VikuWidgetConfig.refreshInterval * 2
        return .content(content)
    }
}

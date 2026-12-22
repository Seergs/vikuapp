import Foundation

public struct InitialSnapshotSummary: Equatable, Sendable {
    public let projectCount: Int
    public let taskCount: Int

    public init(projectCount: Int, taskCount: Int) {
        self.projectCount = projectCount
        self.taskCount = taskCount
    }
}

/// Prepares the saved account's first sync and summarizes its downloaded data.
public protocol InitialSnapshotSummaryProviding: Sendable {
    func prepareInitialSummary(accountID: UUID) async throws -> InitialSnapshotSummary
}

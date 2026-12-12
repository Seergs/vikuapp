import Foundation

/// The refresh ran, and the remaining changes require conflict resolution.
public struct SyncConflictsPending: LocalizedError {
    public init() {}

    public var errorDescription: String? {
        String(localized: "Some changes need your review. Go to Pending Sync in Settings.", bundle: .module)
    }
}

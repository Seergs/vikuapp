import Foundation
import VikunjaCore

/// Rebuildable profile images live in the app's caches directory.
actor AccountAvatarCache: AccountAvatarCaching {
    private let fileURL: URL

    init(accountID: UUID) {
        self.fileURL = URL.cachesDirectory
            .appending(path: "AccountAvatars", directoryHint: .isDirectory)
            .appending(path: accountID.uuidString, directoryHint: .notDirectory)
    }

    func cachedAvatar() async -> Data? {
        try? Data(contentsOf: fileURL)
    }

    func setCachedAvatar(_ data: Data?) async {
        guard !Task.isCancelled else { return }
        if let data {
            try? FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true,
            )
            try? data.write(to: fileURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }
}

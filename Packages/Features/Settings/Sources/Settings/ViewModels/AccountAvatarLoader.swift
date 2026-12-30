import Foundation
import ImageIO
import Observation
import VikunjaCore

@MainActor
@Observable
final class AccountAvatarLoader {
    private(set) var image: CGImage?

    private let avatarRepository: UserAvatarRepositoryProtocol?
    private let avatarCache: AccountAvatarCaching?

    init(repository: UserAvatarRepositoryProtocol?, cache: AccountAvatarCaching?) {
        self.avatarRepository = repository
        self.avatarCache = cache
    }

    func loadCachedImage() async {
        guard image == nil, let data = await avatarCache?.cachedAvatar(), !Task.isCancelled else { return }
        image = Self.decodeAvatar(data)
    }

    func refresh(username: String?) async {
        guard let avatarRepository, let username, !Task.isCancelled else { return }

        do {
            let data = try await avatarRepository.fetchAvatar(username: username)
            try Task.checkCancellation()
            if let data {
                guard let decoded = Self.decodeAvatar(data) else { return }
                image = decoded
            } else {
                image = nil
            }
            await avatarCache?.setCachedAvatar(data)
        } catch {
            // Keep the last valid image when refreshing fails.
        }
    }

    private static func decodeAvatar(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 128,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
}

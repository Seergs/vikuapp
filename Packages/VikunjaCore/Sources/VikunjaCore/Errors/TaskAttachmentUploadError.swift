import Foundation

public enum TaskAttachmentUploadError: LocalizedError, Equatable, Sendable {
    case tooLarge
    case unconfirmed

    public var errorDescription: String? {
        switch self {
        case .tooLarge:
            String(localized: "The file is too large.", bundle: .module)
        case .unconfirmed:
            String(localized: "Couldn't add the attachment.", bundle: .module)
        }
    }
}

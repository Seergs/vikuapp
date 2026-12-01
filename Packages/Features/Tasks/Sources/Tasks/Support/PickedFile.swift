import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A selected or captured file ready to send to the attachment repository.
struct PickedFile: Transferable {
    let data: Data
    let fileName: String
    let mimeType: String

    init(data: Data, fileName: String, mimeType: String) {
        self.data = data
        self.fileName = fileName
        self.mimeType = mimeType
    }

    init?(contentsOf url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }

        guard let data = try? Data(contentsOf: url) else { return nil }
        self.data = data
        self.fileName = url.lastPathComponent
        let resolved = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            ?? UTType(filenameExtension: url.pathExtension)
        self.mimeType = resolved?.preferredMIMEType ?? "application/octet-stream"
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            // The picker owns the temporary URL and can reclaim it after import.
            guard let photo = PickedFile(contentsOf: received.file) else {
                throw CocoaError(.fileReadUnknown)
            }
            return photo
        }
    }
}

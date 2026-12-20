import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import AVFoundation
import UIKit
#endif

@MainActor
struct AttachmentSourceModifier: ViewModifier {
    var isChoosingAttachmentSource: Binding<Bool>?
    var source: Binding<AttachmentSource?>?
    var imagesOnly = false
    let onPick: @MainActor (@escaping @MainActor () async throws -> PickedFile?) async -> Void
    let onReadFailure: @MainActor () -> Void
    /// Called when a picker closes, or the camera can't open, without a file to read.
    var onCancel: (@MainActor () -> Void)?
    @State private var isShowingFileImporter = false
    @State private var receivedFileResult = false
    @State private var isShowingPhotos = false
    @State private var selectedPhoto: PhotosPickerItem?
    #if os(iOS)
    @Environment(\.openURL) private var openURL
    @State private var isShowingCamera = false
    @State private var cameraCapture: AttachmentCamera.Capture?
    @State private var cameraIssue: CameraIssue?
    #endif

    func body(content: Content) -> some View {
        reportingCancellation(content)
            .confirmationDialog(
                Text("Add Attachment", bundle: .module),
                isPresented: isChoosingAttachmentSource ?? .constant(false),
            ) {
                AttachmentSourceActions(onSelect: present)
                Button(role: .cancel) {} label: {
                    Text("Cancel", bundle: .module)
                }
            }
            .onChange(of: source?.wrappedValue) { _, selected in
                guard let selected else { return }
                source?.wrappedValue = nil
                present(selected)
            }
            .fileImporter(
                isPresented: $isShowingFileImporter,
                allowedContentTypes: imagesOnly ? [.image] : [.item],
                allowsMultipleSelection: false,
                onCompletion: importFile,
            )
            .photosPicker(
                isPresented: $isShowingPhotos,
                selection: $selectedPhoto,
                matching: .images,
                preferredItemEncoding: .current,
            )
            .task(id: selectedPhoto) { await importPhoto() }
            #if os(iOS)
            .fullScreenCover(isPresented: $isShowingCamera, onDismiss: attachCapturedPhoto) {
                AttachmentCamera { capture in
                    cameraCapture = capture
                    isShowingCamera = false
                }
                .ignoresSafeArea()
            }
            .alert(
                Text("Camera Unavailable", bundle: .module),
                isPresented: Binding(
                    get: { cameraIssue != nil },
                    set: {
                        if !$0, cameraIssue != nil {
                            cameraIssue = nil
                            onCancel?()
                        }
                    },
                ),
                presenting: cameraIssue,
            ) { issue in
                cameraRecoveryActions(for: issue)
            } message: { issue in
                cameraMessage(for: issue)
            }
            #endif
    }

    private func present(_ selected: AttachmentSource) {
        switch selected {
        case .files:
            isShowingFileImporter = true
        case .photos:
            isShowingPhotos = true
        #if os(iOS)
        case .camera:
            Task { await openCamera() }
        #endif
        }
    }

    private func importFile(_ result: Result<[URL], any Error>) {
        receivedFileResult = true
        switch result {
        case let .success(urls):
            guard let url = urls.first else {
                onCancel?()
                return
            }
            Task {
                await onPick {
                    await Task.detached { PickedFile(contentsOf: url) }.value
                }
            }
        case let .failure(error):
            if (error as? CocoaError)?.code == .userCancelled {
                onCancel?()
            } else {
                onReadFailure()
            }
        }
    }

    /// Neither system picker reports a cancellation, so infer one from a dismissal without a result.
    private func reportingCancellation(_ content: Content) -> some View {
        content
            .onChange(of: isShowingFileImporter) { _, isShowing in
                if isShowing {
                    receivedFileResult = false
                } else {
                    Task { await reportFileImporterDismissal() }
                }
            }
            .onChange(of: isShowingPhotos) { _, isShowing in
                if !isShowing {
                    Task { await reportPhotosDismissal() }
                }
            }
    }

    private func reportFileImporterDismissal() async {
        // iOS closes the file importer without calling its completion when the person cancels.
        await Task.yield()
        if !receivedFileResult {
            onCancel?()
        }
    }

    private func reportPhotosDismissal() async {
        // The picker publishes a selection before it reports dismissal.
        await Task.yield()
        if selectedPhoto == nil {
            onCancel?()
        }
    }

    private func importPhoto() async {
        guard let photo = selectedPhoto else { return }
        await onPick {
            try await photo.loadTransferable(type: PickedFile.self)
        }
        if selectedPhoto == photo {
            selectedPhoto = nil
        }
    }

    #if os(iOS)
    private enum CameraIssue {
        case denied
        case unavailable
    }

    @ViewBuilder
    private func cameraRecoveryActions(for issue: CameraIssue) -> some View {
        if issue == .denied {
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            } label: {
                Text("Open Settings", bundle: .module)
            }
        }
        Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
    }

    private func cameraMessage(for issue: CameraIssue) -> Text {
        switch issue {
        case .denied:
            Text("Allow camera access in Settings to take a photo.", bundle: .module)
        case .unavailable:
            Text("The camera is unavailable right now.", bundle: .module)
        }
    }

    private func openCamera() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                cameraIssue = .denied
                return
            }
        case .denied:
            cameraIssue = .denied
            return
        case .restricted:
            cameraIssue = .unavailable
            return
        @unknown default:
            cameraIssue = .unavailable
            return
        }
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            cameraIssue = .unavailable
            return
        }
        isShowingCamera = true
    }

    private func attachCapturedPhoto() {
        let capture = cameraCapture
        cameraCapture = nil
        switch capture {
        case let .photo(image):
            Task {
                await onPick {
                    // UIKit supplies an image for a camera capture. Encode it at
                    // full resolution and maximum JPEG quality.
                    await Task.detached {
                        image.jpegData(compressionQuality: 1).map {
                            PickedFile(data: $0, fileName: "Photo.jpg", mimeType: "image/jpeg")
                        }
                    }.value
                }
            }
        case .unreadable:
            onReadFailure()
        case .cancelled, nil:
            onCancel?()
        }
    }
    #endif
}

enum AttachmentSource {
    case files
    case photos
    #if os(iOS)
    case camera
    #endif
}

struct AttachmentSourceActions: View {
    let onSelect: (AttachmentSource) -> Void

    var body: some View {
        Button {
            onSelect(.files)
        } label: {
            Label(String(localized: "Files", bundle: .module), systemImage: "folder")
        }
        Button {
            onSelect(.photos)
        } label: {
            Label(String(localized: "Photo Library", bundle: .module), systemImage: "photo.on.rectangle")
        }
        #if os(iOS)
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Button {
                onSelect(.camera)
            } label: {
                Label(String(localized: "Take Photo", bundle: .module), systemImage: "camera")
            }
        }
        #endif
    }
}

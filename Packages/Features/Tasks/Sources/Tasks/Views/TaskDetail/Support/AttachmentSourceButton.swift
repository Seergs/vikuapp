import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import AVFoundation
import UIKit
#endif

struct AttachmentSourceButton: View {
    @Bindable var viewModel: TaskDetailViewModel
    @State private var isChoosingAttachmentSource = false
    @State private var isShowingFileImporter = false
    @State private var isShowingPhotos = false
    @State private var selectedPhoto: PhotosPickerItem?
    #if os(iOS)
    @Environment(\.openURL) private var openURL
    @State private var isShowingCamera = false
    @State private var cameraCapture: AttachmentCamera.Capture?
    @State private var cameraIssue: CameraIssue?
    #endif

    var body: some View {
        SectionHeaderButton(title: String(localized: "Add", bundle: .module)) {
            Task {
                if await viewModel.canStartAddingAttachment() {
                    isChoosingAttachmentSource = true
                }
            }
        }
        .disabled(viewModel.isAddingAttachment)
        .accessibilityLabel(Text("Add Attachment", bundle: .module))
        .accessibilityIdentifier("taskDetail.addAttachment")
        .confirmationDialog(
            Text("Add Attachment", bundle: .module),
            isPresented: $isChoosingAttachmentSource,
        ) {
            sourceActions
        }
        .tint(nil)
        .fileImporter(
            isPresented: $isShowingFileImporter,
            allowedContentTypes: [.item],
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
                    if !$0 {
                        cameraIssue = nil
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
        .textCase(nil)
    }

    @ViewBuilder
    private var sourceActions: some View {
        Button {
            isShowingFileImporter = true
        } label: {
            Label(String(localized: "Files", bundle: .module), systemImage: "folder")
        }
        Button {
            isShowingPhotos = true
        } label: {
            Label(String(localized: "Photo Library", bundle: .module), systemImage: "photo.on.rectangle")
        }
        #if os(iOS)
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Button {
                Task { await openCamera() }
            } label: {
                Label(String(localized: "Take Photo", bundle: .module), systemImage: "camera")
            }
        }
        #endif
    }

    private func importFile(_ result: Result<[URL], any Error>) {
        switch result {
        case let .success(urls):
            if let url = urls.first {
                Task { await viewModel.attachFile(at: url) }
            }
        case let .failure(error):
            if (error as? CocoaError)?.code != .userCancelled {
                viewModel.reportAttachmentReadFailure()
            }
        }
    }

    private func importPhoto() async {
        guard let photo = selectedPhoto else { return }
        await viewModel.prepareAttachment {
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
                await viewModel.prepareAttachment {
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
            viewModel.reportAttachmentReadFailure()
        case .cancelled, nil:
            break
        }
    }
    #endif
}

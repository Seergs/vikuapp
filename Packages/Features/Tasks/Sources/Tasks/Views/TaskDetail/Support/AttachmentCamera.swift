#if os(iOS)
import SwiftUI
import UIKit

struct AttachmentCamera: UIViewControllerRepresentable {
    enum Capture {
        case photo(UIImage)
        case unreadable
        case cancelled
    }

    let onFinish: (Capture) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_: UIImagePickerController, context _: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    @MainActor
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (Capture) -> Void

        init(onFinish: @escaping (Capture) -> Void) {
            self.onFinish = onFinish
        }

        func imagePickerController(
            _: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any],
        ) {
            let image = info[.originalImage] as? UIImage
            onFinish(image.map(Capture.photo) ?? .unreadable)
        }

        func imagePickerControllerDidCancel(_: UIImagePickerController) {
            onFinish(.cancelled)
        }
    }
}
#endif

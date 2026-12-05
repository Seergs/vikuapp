import QuickLook
import SwiftUI
import VikunjaCore

/// Owns the preview and deletion presentations for existing task attachments.
struct AttachmentActionsModifier: ViewModifier {
    @Bindable var viewModel: TaskDetailViewModel
    @Binding var pendingDeletion: TaskAttachment?
    @Binding var previewURL: URL?

    func body(content: Content) -> some View {
        content
            .quickLookPreview($previewURL)
            .confirmationDialog(
                Text("This permanently deletes the attachment.", bundle: .module),
                isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: {
                        if !$0 {
                            pendingDeletion = nil
                        }
                    },
                ),
                titleVisibility: .visible,
                presenting: pendingDeletion,
            ) { attachment in
                Button(role: .destructive) {
                    Task { await viewModel.deleteAttachment(attachment) }
                } label: {
                    Text("Delete Attachment", bundle: .module)
                }
                Button(role: .cancel) {} label: {
                    Text("Cancel", bundle: .module)
                }
            }
    }
}

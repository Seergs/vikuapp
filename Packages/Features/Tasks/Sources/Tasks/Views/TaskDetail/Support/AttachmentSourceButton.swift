import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct AttachmentSourceButton: View {
    @Bindable var viewModel: TaskDetailViewModel
    @State private var isShowingFileImporter = false

    var body: some View {
        SectionHeaderButton(title: String(localized: "Add", bundle: .module)) {
            Task {
                if await viewModel.canStartAddingAttachment() {
                    isShowingFileImporter = true
                }
            }
        }
        .disabled(viewModel.isAddingAttachment)
        .accessibilityLabel(Text("Add Attachment", bundle: .module))
        .accessibilityIdentifier("taskDetail.addAttachment")
        .fileImporter(
            isPresented: $isShowingFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false,
            onCompletion: importFile,
        )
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
}

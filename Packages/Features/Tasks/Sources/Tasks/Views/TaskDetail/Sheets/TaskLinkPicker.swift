import SwiftUI
import VikunjaCore
import VikuRichTextEditor
import VikuUI

/// Picks the task a link leads to. The description editor shows it inside its
/// link sheet.
struct TaskLinkPicker: View {
    let viewModel: TaskLinkPickerViewModel

    @Environment(\.insertRichTextLink) private var insertLink
    @State private var query = ""

    var body: some View {
        TaskPickerList(tasks: viewModel.results, emptyMessage: viewModel.emptyMessage) { task in
            let link = viewModel.link(to: task)
            TaskPickerRow(
                task: task,
                projectTitle: viewModel.projectTitle(for: task),
                note: link == nil ? String(localized: "This task hasn't synced yet", bundle: .module) : nil,
                systemImage: "link",
                isEnabled: link != nil,
            ) {
                if let link {
                    insertLink?(link)
                }
            }
        }
        .searchable(text: $query, prompt: Text("Search tasks...", bundle: .module))
        .navigationTitle(Text("Select a Task", bundle: .module))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: query) { await viewModel.search(query) }
        .task { await viewModel.loadProjects() }
        .task { await viewModel.refreshFrontendURL() }
    }
}

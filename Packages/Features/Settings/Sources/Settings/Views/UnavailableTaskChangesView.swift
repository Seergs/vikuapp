import SwiftUI
import VikuDesignSystem
import VikunjaCore

struct UnavailableTaskChangesView: View {
    let operation: PendingSyncOperation
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let title = operation.targetTitle {
                        Text(verbatim: title)
                            .font(VikuFont.headline)
                    }
                    Text("The task is no longer available. Your changes are saved on this device.", bundle: .module)
                        .font(VikuFont.subheadline)
                }

                let changes = operation.unavailableTaskChanges ?? []
                ForEach(changes.indices, id: \.self) { index in
                    changeRow(changes[index])
                }
            }
            .navigationTitle(Text("Review changes", bundle: .module))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Text("Done", bundle: .module) }
                }
            }
        }
    }

    @ViewBuilder
    private func changeRow(_ change: UnavailableTaskChange) -> some View {
        switch change {
        case let .title(title):
            savedText("Title", value: title)
        case let .description(description):
            savedText("Description", value: RichText.plainText(from: description))
        case let .comment(comment):
            savedText("Comment", value: RichText.plainText(from: comment))
        case let .completion(done):
            Text(done ? "Marked complete" : "Marked incomplete", bundle: .module)
        case let .dueDate(date):
            if let date {
                LabeledContent {
                    Text(date, format: .dateTime.year().month().day().hour().minute())
                } label: {
                    Text("Due date", bundle: .module)
                }
            } else {
                Text("Due date removed", bundle: .module)
            }
        case let .other(action):
            Text(action.displayName, bundle: .module)
        }
    }

    private func savedText(_ label: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: VikuSpacing.xs) {
            Text(label, bundle: .module)
                .font(VikuFont.headline)
            if value.isEmpty {
                Text("Text removed", bundle: .module)
                    .foregroundStyle(.secondary)
            } else {
                Text(verbatim: value)
                    .textSelection(.enabled)
            }
        }
    }
}

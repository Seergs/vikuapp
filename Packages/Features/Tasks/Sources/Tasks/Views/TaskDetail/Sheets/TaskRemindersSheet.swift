import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuUI

struct TaskRemindersSheet: View {
    let viewModel: TaskDetailViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.vikuPalette) private var palette
    @State private var editor: Editor?
    @State private var errorMessage: String?

    /// Reminders have no server ID and identical reminders can coexist.
    private struct RowID: Hashable {
        let reminder: TaskReminder
        let occurrence: Int
    }

    private struct Row: Identifiable {
        let id: RowID
        let index: Int

        var reminder: TaskReminder {
            id.reminder
        }
    }

    private enum Editor: Identifiable {
        case create
        case edit(Row)

        var id: RowID? {
            row?.id
        }

        var row: Row? {
            guard case let .edit(row) = self else { return nil }
            return row
        }
    }

    private var rows: [Row] {
        var occurrences: [TaskReminder: Int] = [:]
        return viewModel.task.reminders.enumerated().map { index, reminder in
            let occurrence = occurrences[reminder, default: 0]
            occurrences[reminder] = occurrence + 1
            return Row(id: RowID(reminder: reminder, occurrence: occurrence), index: index)
        }
    }

    private var shouldDismiss: Bool {
        viewModel.task.reminders.isEmpty && !viewModel.isUpdatingReminders && editor == nil
    }

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    Text(verbatim: errorMessage)
                        .font(VikuFont.footnote)
                        .foregroundStyle(palette.semanticDangerText)
                }

                Button(String(localized: "Add Reminder", bundle: .module), systemImage: "plus") {
                    editor = .create
                }
                .accessibilityIdentifier("taskReminders.add")
                .disabled(viewModel.isUpdatingReminders)

                Section {
                    ForEach(rows) { row in
                        Button {
                            editor = .edit(row)
                        } label: {
                            HStack {
                                TaskReminderLabel(reminder: row.reminder)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(VikuFont.caption)
                                    .foregroundStyle(palette.textTertiary)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("taskReminders.row.\(row.index)")
                        .swipeActions(allowsFullSwipe: false) {
                            Button(
                                String(localized: "Remove Reminder", bundle: .module),
                                systemImage: "trash",
                                role: .destructive,
                            ) {
                                remove(row)
                            }
                            .tint(palette.semanticDanger)
                            .accessibilityIdentifier("taskReminders.remove")
                        }
                    }
                }
                .disabled(viewModel.isUpdatingReminders)
            }
            .navigationTitle(Text("Reminders", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done", bundle: .module)) { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: shouldDismiss, initial: true) { _, shouldDismiss in
            if shouldDismiss {
                dismiss()
            }
        }
        .sheet(item: $editor) { editor in
            ReminderPickerSheet(
                initialReminder: editor.row?.reminder,
                dueDate: viewModel.task.dueDate,
                onSave: { reminder in
                    Task {
                        errorMessage = nil
                        if let row = editor.row {
                            errorMessage = await viewModel.updateReminder(
                                at: row.index, matching: row.reminder, to: reminder,
                            )
                        } else {
                            errorMessage = await viewModel.addReminder(reminder)
                        }
                    }
                },
                onDelete: editor.row.map { row in { remove(row) } },
            )
            .vikuNativeSheetAppearance()
        }
    }

    private func remove(_ row: Row) {
        Task {
            errorMessage = nil
            errorMessage = await viewModel.removeReminder(at: row.index, matching: row.reminder)
        }
    }
}

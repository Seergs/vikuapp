import SwiftUI
import VikuDesignSystem
import VikuNavigation
import VikunjaCore
import VikuUI
#if os(iOS)
import UIKit
#endif

/// A single task's detail screen: completion, due date, priority, labels,
/// subtasks, and dependencies. Pushed as a leaf screen inside whichever
/// feature's `NavigationStack` opened it (Projects, today) — this package
/// owns no `NavigationStack`/`Router` of its own.
///
/// The screen is a shell: each section renders through its own view in
/// `TaskDetail/Sections/`, each sheet through `TaskDetail/Sheets/`, and the
/// shared building blocks live in `TaskDetail/TaskDetailComponents.swift`.
public struct TaskDetailView: View {
    @Bindable var viewModel: TaskDetailViewModel
    /// The hosting stack's router. A tapped relation, the project pill, and a
    /// just-created duplicate all navigate by pushing an `AppRoute` onto it,
    /// resolved by the app target's `.appDestinations(...)` - this package
    /// never imports `Projects` or knows what screen a route resolves to.
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vikuPalette) private var palette
    @Environment(\.pendingSyncStatuses) private var pendingSyncStatuses
    @State private var isShowingDueDatePicker = false
    @State private var reminderSheet: ReminderSheet?
    @State private var isShowingLabelPicker = false
    @State private var isShowingMovePicker = false
    @State private var isShowingDuplicateSheet = false
    @State private var isShowingDeleteConfirmation = false
    @State private var commentPendingDeletion: TaskComment?
    @State private var commentPendingEdit: CommentEditSession?
    @State private var relationEditStep: RelationEditStep?
    @State private var presentedInlineQuickAdd: PresentedInlineQuickAdd?
    @State private var attachmentSource: AttachmentSource?
    @State private var attachmentPendingDeletion: TaskAttachment?
    @State private var attachmentPreviewURL: URL?
    @State private var isEditingTitle = false
    @State private var titleDraft = ""
    @State private var isEditingDescription = false
    @State private var descriptionDraft = ""
    @FocusState private var focusedField: EditableField?
    // The comment composer sits at the very bottom of the scroll content.
    // SwiftUI's automatic keyboard avoidance only
    // shrinks the visible viewport - it doesn't add scrollable room - so once
    // the composer is the last thing on screen there's nowhere left to scroll
    // it above the keyboard. Padding the content by the live keyboard height
    // gives the scroll view that missing room.
    @State private var keyboardHeight: CGFloat = 0
    // Threaded down into `CommentComposer`'s `TextField` so the screen knows
    // to scroll it into view once the keyboard has room to reveal it (see the
    // `keyboardHeight` change handler below) rather than relying solely on
    // iOS's own best-effort scroll, which fires before `keyboardHeight` (and
    // the extra bottom padding it drives) has actually been applied.
    @FocusState private var isCommentComposerFocused: Bool
    private static let commentsAnchorID = "comments-section"

    private enum EditableField: Hashable {
        case title
        case description
    }

    private enum ReminderSheet: Identifiable {
        case create
        case manage

        var id: Self {
            self
        }
    }

    /// Wraps an already-built `QuickAddTaskViewModel` so `.sheet(item:)` can
    /// present it, mirroring `MainTabView.PresentedQuickAdd`: built once,
    /// synchronously, in `onCreateNew`'s tap handler below, never inside a
    /// `.sheet` content closure, so a re-invoked closure can't silently swap
    /// out an already-mounted view model.
    private struct PresentedInlineQuickAdd: Identifiable {
        let id = UUID()
        let viewModel: QuickAddTaskViewModel
    }

    public init(viewModel: TaskDetailViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch viewModel.loadState {
                    case let .failure(message):
                        VikuStatusView(
                            systemImage: "exclamationmark.triangle.fill",
                            title: String(localized: "Couldn't load this task", bundle: .module),
                            message: message,
                            fillsHeight: false,
                        ) {
                            Task { await viewModel.refresh() }
                        }
                        .padding(.top, VikuSpacing.xxl)
                    default:
                        loadedContent
                    }
                }
                .padding(.horizontal, VikuSpacing.md)
                // Keep the comment action above the global quick-add overlay when scrolled to the end.
                .padding(.bottom, VikuSpacing.xxl * 2 + keyboardHeight)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(palette.pageBackground)
            .contentShape(Rectangle())
            .onTapGesture { focusedField = nil }
            .scrollDismissesKeyboard(.interactively)
            // The tap-outside/scroll dismissal above isn't reliable on a physical
            // device once the keyboard is up (a background tap there commonly
            // resigns the keyboard through UIKit without SwiftUI's gesture ever
            // firing) — a checkmark in the nav bar, matching Notes/Reminders, is
            // the dependable way to commit the description edit. The title field
            // doesn't need it: it's single-line, so its own Return key already
            // submits.
            .toolbar {
                if focusedField == .description || focusedField == .title {
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            focusedField = nil
                        } label: {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                        }
                        .accessibilityLabel(Text("Save", bundle: .module))
                        .accessibilityIdentifier("taskDetail.finishEditing")
                    }
                }
                if let status = pendingSyncStatuses[SyncItemKey(kind: .task, id: viewModel.task.id)] {
                    ToolbarItem(placement: .primaryAction) {
                        VikuPendingSyncIndicator(
                            status: status,
                            font: VikuFont.body,
                            showsDetailsOnTap: true,
                        )
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(
                            viewModel.task.isDone
                                ? String(localized: "Mark as Not Done", bundle: .module)
                                : String(localized: "Mark as Done", bundle: .module),
                            systemImage: viewModel.task.isDone ? "circle" : "checkmark.circle",
                        ) {
                            Task { await viewModel.toggleDone() }
                        }
                        Divider()
                        DueDateMenu(
                            currentDueDate: viewModel.task.dueDate,
                            onSelect: { date in Task { await viewModel.setDueDate(date) } },
                            onCustom: { isShowingDueDatePicker = true },
                        )
                        Menu(String(localized: "Priority", bundle: .module), systemImage: "flag") {
                            ForEach(VikunjaTask.Priority.selectable, id: \.self) { priority in
                                Button {
                                    Task { await viewModel.setPriority(priority) }
                                } label: {
                                    HStack {
                                        Text(verbatim: priority.localizedMenuLabel)
                                        if viewModel.task.priority == priority {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        }
                        Button(String(localized: "Labels", bundle: .module), systemImage: "tag") {
                            isShowingLabelPicker = true
                        }
                        Button(String(localized: "Reminders", bundle: .module), systemImage: "bell") {
                            openReminders()
                        }
                        .accessibilityIdentifier("taskDetail.toolbar.reminders")
                        Divider()
                        Button(String(localized: "Add Relation", bundle: .module), systemImage: "link") {
                            relationEditStep = .pickKind(viewModel.task)
                        }
                        Button(
                            String(localized: "Duplicate Task", bundle: .module),
                            systemImage: "plus.square.on.square",
                        ) {
                            isShowingDuplicateSheet = true
                        }
                        Button(String(localized: "Move to Project", bundle: .module), systemImage: "folder") {
                            isShowingMovePicker = true
                        }
                        Divider()
                        // `role: .destructive` alone renders blue here, not red:
                        // the tab bar's brand tint leaks into this menu and
                        // overrides the role's tint, mirroring `ProjectTaskRow`'s
                        // context menu in `Features/Projects`.
                        Button(
                            String(localized: "Delete Task", bundle: .module),
                            systemImage: "trash",
                            role: .destructive,
                        ) {
                            isShowingDeleteConfirmation = true
                        }
                        .tint(palette.semanticDanger)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityIdentifier("taskDetail.more")
                }
            }
            .navigationTitle(Text("Task Details", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .modifier(TaskDetailLoading(viewModel: viewModel))
            .onAppear { viewModel.markVisible() }
            .onDisappear { viewModel.markHidden() }
            #if os(iOS)
            .onReceive(
                NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification),
            ) { notification in
                let info = notification.userInfo
                guard let endFrame = info?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
                      let duration = info?[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval
                else { return }
                let newHeight = max(0, UIScreen.main.bounds.height - endFrame.origin.y)
                withAnimation(.easeInOut(duration: duration)) {
                    keyboardHeight = newHeight
                }
                if newHeight > 0, isCommentComposerFocused {
                    withAnimation(.easeInOut(duration: duration)) {
                        proxy.scrollTo(Self.commentsAnchorID, anchor: .bottom)
                    }
                }
            }
            #endif
            .refreshable {
                await viewModel.refresh()
            }
            .sheet(isPresented: $isShowingDueDatePicker) {
                DueDatePickerSheet(initialDate: viewModel.task.dueDate) { newDate in
                    Task { await viewModel.setDueDate(newDate) }
                }
                .vikuNativeSheetAppearance()
            }
            .sheet(item: $reminderSheet) { sheet in
                switch sheet {
                case .create:
                    ReminderPickerSheet(
                        initialReminder: nil,
                        dueDate: viewModel.task.dueDate,
                        onSave: { reminder in Task { await viewModel.addReminderFromDetail(reminder) } },
                    )
                    .vikuNativeSheetAppearance()
                case .manage:
                    TaskRemindersSheet(viewModel: viewModel)
                        .vikuNativeSheetAppearance()
                }
            }
            .sheet(isPresented: $isShowingLabelPicker) {
                LabelPickerSheet(
                    taskLabels: viewModel.task.labels,
                    allLabels: viewModel.allLabels,
                    labelAliases: viewModel.labelCatalog.aliases,
                    onLoad: { await viewModel.loadAllLabels() },
                    onToggle: { label in Task { await viewModel.toggleLabel(label) } },
                    onCreate: { title, hexColor in
                        await viewModel.createAndAddLabel(title: title, hexColor: hexColor)
                    },
                )
                .vikuNativeSheetAppearance()
            }
            .sheet(isPresented: $isShowingMovePicker) {
                ProjectPickerSheet(
                    title: String(localized: "Move to Project", bundle: .module),
                    projects: viewModel.allProjects,
                    selectedProjectID: nil,
                    disablingSelectionOf: viewModel.task.projectID,
                ) { project in
                    guard let project else { return }
                    Task {
                        if await viewModel.move(to: project) {
                            dismiss()
                        }
                    }
                }
                .vikuNativeSheetAppearance()
                .task { await viewModel.loadAllProjects() }
            }
            .sheet(isPresented: $isShowingDuplicateSheet) {
                DuplicateTaskSheetView(
                    makeViewModel: { viewModel.makeDuplicateTaskViewModel() },
                    onDuplicated: { task, project in
                        // Reuses the same push path a tapped relation row takes.
                        router.push(.taskDetail(task, project))
                    },
                )
                .vikuNativeSheetAppearance()
            }
            .confirmationDialog(
                Text("This permanently deletes the task.", bundle: .module),
                isPresented: $isShowingDeleteConfirmation,
                titleVisibility: .visible,
            ) {
                Button(role: .destructive) {
                    Task {
                        if await viewModel.deleteTask() {
                            dismiss()
                        }
                    }
                } label: {
                    Text("Delete Task", bundle: .module)
                }
                Button(role: .cancel) {} label: {
                    Text("Cancel", bundle: .module)
                }
            }
            .confirmationDialog(
                Text("This permanently deletes the comment.", bundle: .module),
                isPresented: Binding(
                    get: { commentPendingDeletion != nil },
                    set: {
                        if !$0 {
                            commentPendingDeletion = nil
                        }
                    },
                ),
                titleVisibility: .visible,
                presenting: commentPendingDeletion,
            ) { comment in
                Button(role: .destructive) {
                    Task { await viewModel.deleteComment(comment) }
                } label: {
                    Text("Delete Comment", bundle: .module)
                }
                Button(role: .cancel) {} label: {
                    Text("Cancel", bundle: .module)
                }
            }
            .sheet(item: $commentPendingEdit) { session in
                EditCommentSheet(session: session) { newText in
                    Task { await viewModel.editComment(session.comment, newText: newText) }
                }
                .vikuNativeSheetAppearance()
            }
            // Description and comments both render rich text; their embedded
            // images load through the screen's loader and open in QuickLook.
            .richTextImageLoader(viewModel.inlineImageLoader)
            .onRichTextImageTap(openInlineImage)
            .modifier(
                AttachmentActionsModifier(
                    viewModel: viewModel,
                    pendingDeletion: $attachmentPendingDeletion,
                    previewURL: $attachmentPreviewURL,
                ),
            )
            .modifier(AttachmentSourcePicker(
                viewModel: viewModel,
                selectedSource: $attachmentSource,
            ))
            .sheet(item: $relationEditStep) { step in
                switch step {
                case let .pickKind(task):
                    RelationKindPickerSheet { kind in
                        relationEditStep = .pickTask(task, kind)
                    }
                    .vikuNativeSheetAppearance()
                case let .pickTask(_, kind):
                    RelationTaskPickerSheet(
                        kind: kind,
                        results: viewModel.relationSearchResults,
                        projectTitle: { candidate in viewModel.projectTitle(forProjectID: candidate.projectID) },
                        onAppear: {
                            await viewModel.loadAllProjects()
                            await viewModel.loadRelationSuggestions()
                        },
                        onSearch: { query in await viewModel.searchTasksForRelation(query: query) },
                        onSelect: { candidate in
                            let relation = TaskRelation(
                                id: candidate.id, title: candidate.title,
                                isDone: candidate.isDone, projectID: candidate.projectID,
                            )
                            Task { await viewModel.addRelation(relation, kind: kind) }
                            relationEditStep = nil
                        },
                        onCreateNew: { query in
                            let quickAddViewModel = viewModel.makeQuickAddTaskViewModel(
                                prefilledTitle: query, relationKind: kind,
                            )
                            presentedInlineQuickAdd = PresentedInlineQuickAdd(viewModel: quickAddViewModel)
                            relationEditStep = nil
                        },
                    )
                    .vikuNativeSheetAppearance()
                }
            }
            .sheet(item: $presentedInlineQuickAdd) { presented in
                QuickAddSheetView(viewModel: presented.viewModel)
                    .vikuNativeSheetAppearance()
            }
            .onChange(of: focusedField) { previous, current in
                if previous == .title, current != .title {
                    commitTitleEdit()
                }
                if previous == .description, current != .description {
                    commitDescriptionEdit()
                }
            }
        }
    }

    private func beginEditingTitle() {
        titleDraft = viewModel.task.title
        isEditingTitle = true
        focusedField = .title
    }

    private func commitTitleEdit() {
        isEditingTitle = false
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != viewModel.task.title else { return }
        Task { await viewModel.setTitle(trimmed) }
    }

    private func beginEditingDescription() {
        // The stored value is the web editor's HTML. Editing it as rich text
        // isn't supported yet, so an empty description (often `<p></p>`) opens
        // a blank field rather than showing that markup; a non-empty one still
        // opens its raw HTML (see `commitDescriptionEdit`).
        let stored = viewModel.task.description ?? ""
        descriptionDraft = RichText.isEmpty(stored) ? "" : stored
        isEditingDescription = true
        focusedField = .description
    }

    private func commitDescriptionEdit() {
        isEditingDescription = false
        let trimmed = descriptionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let newDescription = trimmed.isEmpty ? nil : trimmed
        guard newDescription != viewModel.task.description else { return }
        // Don't fire a write when both the draft and the stored value are
        // effectively empty (stored is often the editor's `<p></p>`).
        if newDescription == nil, RichText.isEmpty(viewModel.task.description ?? "") {
            return
        }
        Task { await viewModel.setDescription(newDescription) }
    }

    private func openReminders() {
        guard !viewModel.isUpdatingReminders else { return }
        reminderSheet = viewModel.task.reminders.isEmpty ? .create : .manage
    }

    private func openRelation(_ relation: TaskRelation) {
        Task {
            if let (task, project) = await viewModel.loadRelatedTask(relation) {
                router.push(.taskDetail(task, project))
            }
        }
    }

    private func openAttachment(_ attachment: TaskAttachment) {
        Task {
            attachmentPreviewURL = await viewModel.attachmentPreviewURL(for: attachment)
        }
    }

    private func openInlineImage(_ image: RichTextImage) {
        Task {
            attachmentPreviewURL = await viewModel.inlineImagePreviewURL(for: image)
        }
    }

    @ViewBuilder
    private var loadedContent: some View {
        let task = viewModel.task
        let project = viewModel.project

        Button {
            router.push(.projectOverview(project))
        } label: {
            ProjectPill(project: project)
        }
        .buttonStyle(.plain)
        .padding(.top, VikuSpacing.sm)

        HStack(alignment: .top, spacing: VikuSpacing.sm + VikuSpacing.xxs) {
            Button {
                Task { await viewModel.toggleDone() }
            } label: {
                TaskDetailCheckbox(isDone: task.isDone, color: swatchColor(project))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("taskDetail.completion")
            .accessibilityLabel(task.isDone
                ? Text("Mark as Not Done", bundle: .module)
                : Text("Mark as Done", bundle: .module))
            .padding(.top, VikuSpacing.xxs)

            if isEditingTitle {
                TextField(String(localized: "Task title", bundle: .module), text: $titleDraft, axis: .vertical)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Color.primary)
                    .focused($focusedField, equals: .title)
            } else {
                Text(verbatim: task.title)
                    .accessibilityIdentifier("taskDetail.title")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Color.primary)
                    .strikethrough(task.isDone)
                    .contentShape(Rectangle())
                    .onTapGesture { beginEditingTitle() }
            }
        }
        .padding(.top, VikuSpacing.sm)

        if task.isBlocked {
            BlockedBanner(waitingOn: task.dependsOn.filter { !$0.isDone }.count)
                .padding(.top, VikuSpacing.md)
        }

        descriptionRow(task: task)

        TaskMetadataSection(
            viewModel: viewModel,
            onEditDueDate: { isShowingDueDatePicker = true },
            onOpenReminders: openReminders,
            onEditLabels: { isShowingLabelPicker = true },
        )

        if !task.subtasks.isEmpty {
            SubtasksSection(
                subtasks: task.subtasks,
                color: swatchColor(project),
                onAdd: addSubtask,
                onTap: openRelation,
                onToggleDone: { relation in Task { await viewModel.toggleDone(for: relation, kind: .subtask) } },
                onRemove: { relation in Task { await viewModel.removeRelation(relation, kind: .subtask) } },
            )
        }

        AttachmentsSection(
            viewModel: viewModel,
            onSelectSource: { attachmentSource = $0 },
            onOpen: openAttachment,
            onDelete: { attachmentPendingDeletion = $0 },
        )

        let relationGroups = RelationsSection.groups(for: task)
        if !relationGroups.isEmpty {
            RelationsSection(
                viewModel: viewModel,
                groups: relationGroups,
                onAdd: addRelation,
                onOpenRelation: openRelation,
            )
        }

        detailShortcuts(hasRelations: !relationGroups.isEmpty)

        CommentsSection(
            viewModel: viewModel,
            onEdit: { commentPendingEdit = CommentEditSession(comment: $0) },
            onDelete: { commentPendingDeletion = $0 },
            isComposerFocused: $isCommentComposerFocused,
        )
        // The extra bottom padding is inside the scrolled-to id, so
        // `anchor: .bottom` below leaves this much breathing room between
        // the composer and the keyboard instead of butting flush against it.
        .padding(.bottom, VikuSpacing.md)
        .id(Self.commentsAnchorID)
    }

    private func addSubtask() {
        relationEditStep = .pickTask(viewModel.task, .subtask)
    }

    private func addRelation() {
        relationEditStep = .pickKind(viewModel.task)
    }

    @ViewBuilder
    private func detailShortcuts(hasRelations: Bool) -> some View {
        let needsSubtasks = viewModel.task.subtasks.isEmpty
        let needsAttachments = viewModel.attachmentsLoadState == .loaded && viewModel.attachments.isEmpty
        if needsSubtasks || needsAttachments || !hasRelations {
            FlowLayout(spacing: VikuSpacing.sm) {
                if needsSubtasks {
                    DetailShortcutButton(
                        title: String(localized: "Subtasks", bundle: .module),
                        icon: "checklist",
                        action: addSubtask,
                    )
                    .accessibilityIdentifier("taskDetail.addSubtask")
                }
                if needsAttachments {
                    AttachmentSourceButton(
                        viewModel: viewModel,
                        style: .shortcut,
                        onSelect: { attachmentSource = $0 },
                    )
                }
                if !hasRelations {
                    DetailShortcutButton(
                        title: String(localized: "Relate", bundle: .module),
                        icon: "link",
                        action: addRelation,
                    )
                    .accessibilityIdentifier("taskDetail.addRelation")
                }
            }
            .padding(.top, VikuSpacing.xl - VikuSpacing.xs)
        }
    }

    @ViewBuilder
    private func descriptionRow(task: VikunjaTask) -> some View {
        let description = task.description ?? ""
        let blocks = RichText.parse(description)

        VStack(alignment: .leading, spacing: 0) {
            if isEditingDescription {
                descriptionEditor
            } else if !blocks.isEmpty {
                let richText = RichTextView(
                    blocks: blocks,
                    taskTogglingEnabled: !viewModel.isUpdatingDescriptionCheckbox,
                    onTaskToggle: { index in
                        Task { await viewModel.toggleDescriptionCheckbox(at: index, in: description) }
                    },
                    onTextTap: beginEditingDescription,
                )
                richText.foregroundStyle(palette.textSecondary)

                if !richText.hasTextTapTarget {
                    Button(action: beginEditingDescription) {
                        Text("Edit Description", bundle: .module)
                            .font(VikuFont.footnote)
                            .foregroundStyle(palette.textSecondary)
                            .frame(minHeight: VikuSpacing.xxl)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("taskDetail.editDescription")
                }
            } else {
                Text("Add description...", bundle: .module)
                    .font(VikuFont.callout)
                    .foregroundStyle(palette.textTertiary)
                    .contentShape(Rectangle())
                    .onTapGesture { beginEditingDescription() }
            }
        }
        .padding(.top, VikuSpacing.md)
    }

    private var descriptionEditor: some View {
        // Return inserts a line break. The toolbar checkmark or a change
        // in focus commits the edit.
        TextField(
            String(localized: "Add description...", bundle: .module),
            text: $descriptionDraft,
            axis: .vertical,
        )
        .font(VikuFont.callout)
        .foregroundStyle(palette.textSecondary)
        .focused($focusedField, equals: .description)
        .accessibilityIdentifier("taskDetail.descriptionEditor")
    }

    private func swatchColor(_ project: Project) -> Color {
        Color(vikuHex: project.hexColor) ?? palette.brand
    }
}

private struct TaskDetailLoading: ViewModifier {
    let viewModel: TaskDetailViewModel

    func body(content: Content) -> some View {
        content
            .task { await viewModel.start() }
            .task { await viewModel.observeLocalChanges() }
            .task { await viewModel.loadAttachments() }
    }
}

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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.vikuPalette) private var palette
    @Environment(\.pendingSyncStatuses) private var pendingSyncStatuses
    @State private var hasFinishedBannerEntryDelay = false
    @State private var isShowingDueDatePicker = false
    @State private var reminderSheet: ReminderSheet?
    @State private var isShowingLabelPicker = false
    @State private var isShowingMovePicker = false
    @State private var isShowingDuplicateSheet = false
    @State private var isShowingDeleteConfirmation = false
    @State private var blockedCompletion = BlockedCompletionGate()
    @State private var commentPendingDeletion: TaskComment?
    @State private var commentPendingEdit: CommentEditSession?
    @State private var relationEditStep: RelationEditStep?
    @State private var presentedInlineQuickAdd: PresentedInlineQuickAdd?
    @State private var isChoosingAttachmentSource = false
    @State private var attachmentPendingDeletion: TaskAttachment?
    @State private var attachmentPreviewURL: URL?
    @State private var isEditingTitle = false
    @State private var titleDraft = ""
    @State private var descriptionPendingEdit: DescriptionEditSession?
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
        let bannerConflict = hasFinishedBannerEntryDelay ? viewModel.conflict : nil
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
                        if let reference = bannerConflict {
                            TaskConflictBanner {
                                router.push(.taskConflict(operationID: reference.operationID))
                            }
                            .padding(.top, VikuSpacing.sm)
                            .padding(.bottom, VikuSpacing.sm)
                            .accessibilityIdentifier("taskDetail.conflictBanner")
                            .transition(.opacity)
                        }
                        loadedContent
                    }
                }
                .animation(reduceMotion ? nil : .default, value: bannerConflict?.operationID)
                // On the whole stack, so the content below glides along with the row.
                .animation(
                    reduceMotion ? nil : .smooth(duration: 0.35),
                    value: BlockedByRow.Content(dependencies: viewModel.task.dependsOn),
                )
                .padding(.horizontal, VikuSpacing.md)
                .padding(.bottom, keyboardHeight)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(palette.pageBackground)
            .contentShape(Rectangle())
            .onTapGesture { focusedField = nil }
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                if viewModel.loadState.failureMessage == nil {
                    taskActionsToolbar
                }
                if focusedField != nil {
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
                            toggleDone()
                        }
                        Button {
                            beginEditingDescription()
                        } label: {
                            Label {
                                Text("Edit Description", bundle: .module)
                            } icon: {
                                Image(systemName: "pencil")
                            }
                        }
                        Divider()
                        DueDateMenu(
                            currentDueDate: viewModel.task.dueDate,
                            onSelect: { date in Task { await viewModel.setDueDate(date) } },
                            onCustom: { isShowingDueDatePicker = true },
                        )
                        Divider()
                        Button(String(localized: "Add Relation", bundle: .module), systemImage: "link") {
                            addRelation()
                        }
                        Button(String(localized: "Add Attachment", bundle: .module), systemImage: "paperclip") {
                            openAttachmentSources()
                        }
                        .disabled(viewModel.isAddingAttachment)
                        Divider()
                        Button(
                            String(localized: "Duplicate Task", bundle: .module),
                            systemImage: "plus.square.on.square",
                        ) {
                            isShowingDuplicateSheet = true
                        }
                        Button(String(localized: "Move to Project", bundle: .module), systemImage: "folder") {
                            isShowingMovePicker = true
                        }
                        .disabled(viewModel.isMovingProject)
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
            .toolbar(
                isCommentComposerFocused && keyboardHeight > 0 ? .hidden : .automatic,
                for: .bottomBar,
            )
            #endif
            .modifier(TaskDetailLoading(viewModel: viewModel))
            .task {
                guard !hasFinishedBannerEntryDelay else { return }
                // Let the detail's 450 ms entry slide settle before inserting the banner.
                do {
                    try await Task.sleep(for: .milliseconds(500))
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                hasFinishedBannerEntryDelay = true
            }
            #if os(iOS)
            .onReceive(
                NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification),
            ) { notification in
                let info = notification.userInfo
                guard let endFrame = info?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
                      let duration = info?[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval
                else { return }
                let newHeight = max(0, UIScreen.main.bounds.height - endFrame.origin.y)
                let animation: Animation? = reduceMotion ? nil : .easeInOut(duration: duration)
                withAnimation(animation) {
                    keyboardHeight = newHeight
                }
                if newHeight > 0, isCommentComposerFocused {
                    withAnimation(animation) {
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
                    Task { await viewModel.move(to: project) }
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
            .blockedCompletionConfirmation($blockedCompletion)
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
            .sheet(
                item: $descriptionPendingEdit,
                onDismiss: { Task { await viewModel.refreshDescriptionDraft() } },
                content: { session in
                    EditDescriptionSheet(
                        session: session,
                        inlineImageLoader: viewModel.inlineImageLoader,
                        currentDescription: { viewModel.task.description },
                        checkImageUpload: viewModel.checkDescriptionImageUpload,
                        uploadImage: viewModel.uploadDescriptionImage,
                        hapticPresenter: viewModel.hapticPresenter,
                        onSave: { draft, originalHTML in
                            try await viewModel.saveDescriptionEdit(draft, replacing: originalHTML, for: session.taskID)
                        },
                    )
                },
            )
            .task(id: viewModel.task.id) { await viewModel.refreshDescriptionDraft() }
            .sheet(item: $commentPendingEdit) { session in
                EditCommentSheet(session: session) { newText in
                    await viewModel.editComment(session.comment, newText: newText)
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
            .modifier(
                AttachmentSourceModifier(
                    isChoosingAttachmentSource: $isChoosingAttachmentSource,
                    onPick: viewModel.prepareAttachment,
                    onReadFailure: viewModel.reportAttachmentReadFailure,
                ),
            )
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
                        sourceTask: viewModel.task,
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
        guard let session = viewModel.makeDescriptionEditSession() else { return }
        focusedField = nil
        isCommentComposerFocused = false
        descriptionPendingEdit = session
    }

    private func openReminders() {
        guard !viewModel.isUpdatingReminders else { return }
        reminderSheet = viewModel.task.reminders.isEmpty ? .create : .manage
    }

    private func toggleDone() {
        let isDone = viewModel.task.isDone
        blockedCompletion.toggleDone(viewModel.task) {
            // A sync may have changed it while the confirmation was open.
            guard viewModel.task.isDone == isDone else { return }
            Task { await viewModel.toggleDone() }
        }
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

    private func openAttachmentSources() {
        Task {
            if await viewModel.canStartAddingAttachment() {
                isChoosingAttachmentSource = true
            }
        }
    }

    private func addSubtask() {
        relationEditStep = .pickTask(viewModel.task, .subtask)
    }

    private func addRelation() {
        relationEditStep = .pickKind(viewModel.task)
    }

    private var taskActionsPlacement: ToolbarItemPlacement {
        #if os(iOS)
        .bottomBar
        #else
        .automatic
        #endif
    }

    /// Brand marks an action whose data the task already has; the rest stay
    /// neutral so the inherited brand tint doesn't color every icon.
    private func actionTint(isSet: Bool) -> Color {
        isSet ? palette.brand : Color.primary
    }

    /// The three most frequent additions, leading-aligned, with completion on
    /// its own at the trailing edge. Relations and attachments are less
    /// frequent and live in the "…" menu.
    @ToolbarContentBuilder
    private var taskActionsToolbar: some ToolbarContent {
        let task = viewModel.task
        ToolbarItemGroup(placement: taskActionsPlacement) {
            Button {
                isShowingLabelPicker = true
            } label: {
                Label(String(localized: "Add labels…", bundle: .module), systemImage: "tag")
                    .labelStyle(.iconOnly)
            }
            .tint(actionTint(isSet: !task.labels.isEmpty))
            .accessibilityIdentifier("taskDetail.addLabels")

            Button {
                reminderSheet = .create
            } label: {
                Label(String(localized: "Add Reminder", bundle: .module), systemImage: "bell")
                    .labelStyle(.iconOnly)
            }
            .disabled(viewModel.isUpdatingReminders)
            .tint(actionTint(isSet: !task.reminders.isEmpty))
            .accessibilityIdentifier("taskDetail.addReminder")

            Button(action: addSubtask) {
                Label(String(localized: "Add Subtask", bundle: .module), systemImage: "checklist")
                    .labelStyle(.iconOnly)
            }
            .tint(actionTint(isSet: !task.subtasks.isEmpty))
            .accessibilityIdentifier("taskDetail.addSubtask")
        }
        if #available(iOS 26.0, macOS 26.0, *) {
            ToolbarSpacer(.flexible, placement: taskActionsPlacement)
            ToolbarItem(placement: taskActionsPlacement) {
                // Completing is the screen's main action, so it gets the brand
                // fill; undoing it stays neutral.
                if task.isDone {
                    completionToolbarButton
                        .tint(Color.primary)
                } else {
                    completionToolbarButton
                        .buttonStyle(.glassProminent)
                        .tint(palette.brand)
                }
            }
        } else {
            ToolbarItem(placement: taskActionsPlacement) {
                completionToolbarButton
                    .tint(task.isDone ? Color.primary : palette.brand)
            }
        }
    }

    private var completionToolbarButton: some View {
        let isDone = viewModel.task.isDone
        return Button {
            toggleDone()
        } label: {
            Label {
                isDone
                    ? Text("Mark as Not Done", bundle: .module)
                    : Text("Mark as Done", bundle: .module)
            } icon: {
                if isDone {
                    Image(systemName: "arrow.uturn.backward")
                } else {
                    completionCheckmark
                }
            }
            .labelStyle(.iconOnly)
        }
        .accessibilityIdentifier("taskDetail.toolbarCompletion")
    }

    /// The system toolbar draws every symbol at its own size and ignores font
    /// and image scale, so the smaller checkmark is drawn into a plain image.
    private var completionCheckmark: Image {
        #if os(iOS)
        let configuration = UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
        if let symbol = UIImage(systemName: "checkmark", withConfiguration: configuration)?
            .withTintColor(UIColor(completionForeground), renderingMode: .alwaysOriginal) {
            let image = UIGraphicsImageRenderer(size: symbol.size).image { _ in
                symbol.draw(at: .zero)
            }
            return Image(uiImage: image.withRenderingMode(.alwaysOriginal))
        }
        #endif
        return Image(systemName: "checkmark")
    }

    /// Before iOS 26 the button has no brand fill behind the icon.
    private var completionForeground: Color {
        if #available(iOS 26.0, macOS 26.0, *) {
            palette.brandForeground
        } else {
            palette.brand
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
                toggleDone()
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
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("taskDetail.titleField")
            } else {
                Text(verbatim: task.title)
                    .accessibilityIdentifier("taskDetail.title")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Color.primary)
                    .strikethrough(task.isDone)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { beginEditingTitle() }
            }
        }
        .padding(.top, VikuSpacing.sm)

        if let content = BlockedByRow.Content(dependencies: task.dependsOn) {
            BlockedByRow(content: content, onOpen: openRelation)
                .padding(.top, VikuSpacing.xs)
                .transition(.opacity)
        }

        descriptionRow(task: task)

        DueDatePriorityRows(viewModel: viewModel) { isShowingDueDatePicker = true }

        RemindersSection(
            reminders: task.reminders,
            deliveryWarning: viewModel.reminderDeliveryWarning,
            onOpen: openReminders,
        )

        LabelsSection(labels: task.labels) { isShowingLabelPicker = true }

        SubtasksSection(
            subtasks: task.subtasks,
            color: swatchColor(project),
            onAdd: addSubtask,
            onTap: openRelation,
            onToggleDone: { relation in Task { await viewModel.toggleDone(for: relation, kind: .subtask) } },
            onRemove: { relation in Task { await viewModel.removeRelation(relation, kind: .subtask) } },
        )

        RelationsSection(
            viewModel: viewModel,
            onAdd: addRelation,
            onOpenRelation: openRelation,
        )

        AttachmentsSection(
            viewModel: viewModel,
            onOpen: openAttachment,
            onDelete: { attachmentPendingDeletion = $0 },
            onAdd: openAttachmentSources,
        )

        CommentsSection(
            viewModel: viewModel,
            onEdit: { commentPendingEdit = CommentEditSession(comment: $0) },
            onDelete: { commentPendingDeletion = $0 },
            onReviewConflict: { router.push(.commentConflict(operationID: $0.operationID)) },
            isComposerFocused: $isCommentComposerFocused,
        )
        .id(Self.commentsAnchorID)
    }

    @ViewBuilder
    private func descriptionRow(task: VikunjaTask) -> some View {
        descriptionPreview(task: task)
        if let updatedAt = viewModel.descriptionDraftUpdatedAt {
            descriptionDraftRow(updatedAt: updatedAt)
        }
    }

    private func descriptionDraftRow(updatedAt: Date) -> some View {
        VStack(spacing: VikuSpacing.sm) {
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.md) {
                HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.xs) {
                    Image(systemName: "pencil")
                        .accessibilityHidden(true)
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        let age = RelativeTimeFormatter.string(for: updatedAt, relativeTo: context.date)
                        Text("Unsaved draft \(age)", bundle: .module)
                    }
                    .accessibilityIdentifier("taskDetail.descriptionDraft")
                }
                .foregroundStyle(palette.textSecondary)

                Spacer(minLength: 0)
                Button(action: beginEditingDescription) {
                    HStack(spacing: VikuSpacing.xs) {
                        Text("Continue", bundle: .module)
                        Image(systemName: "chevron.forward")
                            .font(VikuFont.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                }
            }
            .font(VikuFont.footnote)
        }
        .padding(.top, VikuSpacing.sm)
    }

    @ViewBuilder
    private func descriptionPreview(task: VikunjaTask) -> some View {
        let description = task.description ?? ""
        let blocks = RichText.parse(description)

        VStack(alignment: .leading, spacing: 0) {
            if !blocks.isEmpty {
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
                            .frame(maxWidth: .infinity, minHeight: VikuSpacing.xxl, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("taskDetail.editDescription")
                }
            } else {
                Button(action: beginEditingDescription) {
                    Text("Add description...", bundle: .module)
                        .font(VikuFont.callout)
                        .foregroundStyle(palette.textTertiary)
                        .frame(maxWidth: .infinity, minHeight: VikuSpacing.xxl, alignment: .leading)
                        .padding(.top, VikuSpacing.md)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, blocks.isEmpty ? 0 : VikuSpacing.md)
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
            .task { await viewModel.observeConflict() }
            .task { await viewModel.observeCommentConflicts() }
            .task { await viewModel.loadAttachments() }
    }
}

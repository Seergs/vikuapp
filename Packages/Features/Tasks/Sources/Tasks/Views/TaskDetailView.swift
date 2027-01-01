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
    @Environment(\.openURL) private var openURL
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
    @State private var commentEditSession: CommentEditSession?
    @State private var commentEditorHeight: CGFloat = 0
    @State private var relationEditStep: RelationEditStep?
    @State private var presentedInlineQuickAdd: PresentedInlineQuickAdd?
    @State private var isChoosingAttachmentSource = false
    @State private var attachmentPendingDeletion: TaskAttachment?
    @State private var attachmentPreviewURL: URL?
    @State private var isEditingTitle = false
    @State private var titleDraft = ""
    @State private var descriptionPendingEdit: DescriptionEditSession?
    @FocusState private var focusedField: EditableField?
    @FocusState private var isCommentComposerFocused: Bool
    @State private var postedCommentCount = 0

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
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .modifier(CommentFieldReveal(
            field: activeCommentField,
            editorHeight: commentEditorHeight,
            postedCommentCount: postedCommentCount,
        ))
        .environment(\.openURL, openLink)
        .background(palette.pageBackground)
        .contentShape(Rectangle())
        .onTapGesture {
            focusedField = nil
            isCommentComposerFocused = false
        }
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
            activeCommentField != nil ? .hidden : .automatic,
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
                    taskLinkPicker: viewModel.makeTaskLinkPickerViewModel(),
                    onSave: { draft, originalHTML in
                        try await viewModel.saveDescriptionEdit(draft, replacing: originalHTML, for: session.taskID)
                    },
                )
            },
        )
        .task(id: viewModel.task.id) { await viewModel.refreshDescriptionDraft() }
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

    private var activeCommentField: CommentFieldReveal.Field? {
        if commentEditSession != nil {
            return .editor
        }
        return isCommentComposerFocused ? .composer : nil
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

    /// Opens a linked task in place, and every other link as usual.
    private var openLink: OpenURLAction {
        OpenURLAction { url in
            guard let linked = viewModel.linkedTask(at: url) else { return .systemAction }
            // A link to this same task has nowhere to go.
            guard linked.id != viewModel.task.id else { return .handled }
            Task {
                if let (task, project) = await viewModel.loadLinkedTask(linked) {
                    router.push(.taskDetail(task, project))
                } else {
                    openURL(url)
                }
            }
            return .handled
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

            Button(action: openReminders) {
                Label(
                    task.reminders.isEmpty
                        ? String(localized: "Add Reminder", bundle: .module)
                        : String(localized: "Reminders", bundle: .module),
                    systemImage: "bell",
                )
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
            onTap: openRelation,
            onToggleDone: { relation in Task { await viewModel.toggleDone(for: relation, kind: .subtask) } },
            onRemove: { relation in Task { await viewModel.removeRelation(relation, kind: .subtask) } },
        )

        RelationsSection(
            viewModel: viewModel,
            onOpenRelation: openRelation,
        )

        AttachmentsSection(
            viewModel: viewModel,
            onOpen: openAttachment,
            onDelete: { attachmentPendingDeletion = $0 },
        )

        CommentsSection(
            viewModel: viewModel,
            editSession: $commentEditSession,
            editorHeight: $commentEditorHeight,
            onDelete: { commentPendingDeletion = $0 },
            onReviewConflict: { router.push(.commentConflict(operationID: $0.operationID)) },
            isComposerFocused: $isCommentComposerFocused,
            postedCommentCount: $postedCommentCount,
        )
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
                    taskLinks: viewModel.taskLinks,
                    taskTogglingEnabled: !viewModel.isUpdatingDescriptionCheckbox,
                    onTaskToggle: { index in
                        Task { await viewModel.toggleDescriptionCheckbox(at: index, in: description) }
                    },
                    onTextTap: beginEditingDescription,
                )
                richText
                    .foregroundStyle(palette.textSecondary)
                    // The tap gesture isn't announced, so VoiceOver gets a named action.
                    .accessibilityAction(named: Text("Edit Description", bundle: .module), beginEditingDescription)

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

/// Keeps the whole comment box visible while a comment is being written or
/// edited. The system only reveals the text field's cursor, which leaves the
/// box drawn around it partly behind the keyboard. Posting a comment also
/// pushes the box down by the height of the new row, without any keyboard
/// change to react to.
private struct CommentFieldReveal: ViewModifier {
    enum Field {
        case composer
        case editor
    }

    let field: Field?
    let editorHeight: CGFloat
    let postedCommentCount: Int
    @State private var visibleHeight: CGFloat = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            ScrollViewReader { proxy in
                content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                    // Rounded because the inset can waver by fractions of a point
                    // mid-animation, and each change would restart the scroll.
                    geometry.contentInsets.bottom.rounded()
                } action: { previousInset, inset in
                    // A shrinking inset means the keyboard is leaving, possibly under the
                    // person's finger, so the scroll position is theirs.
                    guard let field, inset > previousInset else { return }
                    reveal(field, with: proxy)
                }
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    // Already excludes the bars and the keyboard.
                    geometry.containerSize.height
                } action: { _, height in
                    visibleHeight = height
                }
                .onChange(of: postedCommentCount) {
                    guard field == .composer else { return }
                    reveal(.composer, with: proxy)
                }
                .onChange(of: editorHeight) { previousHeight, height in
                    // When the comment is taller than the screen, the system keeps
                    // the cursor visible and there is no whole box to show.
                    guard previousHeight > 0, height > previousHeight, height < visibleHeight else { return }
                    reveal(.editor, with: proxy)
                }
            }
        } else {
            content
        }
    }

    private func reveal(_ field: Field, with proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .default) {
            switch field {
            case .composer:
                proxy.scrollTo(CommentsSection.composerID, anchor: .bottom)
            case .editor:
                // The comment is already on screen, so it only moves as far as
                // the keyboard requires.
                proxy.scrollTo(CommentsSection.editorID)
            }
        }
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
            .task(id: viewModel.taskLinkSources) { await viewModel.refreshTaskLinks() }
    }
}

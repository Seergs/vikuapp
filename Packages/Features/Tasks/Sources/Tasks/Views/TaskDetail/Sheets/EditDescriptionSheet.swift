import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuRichTextEditor
import VikuUI
#if os(iOS)
import UIKit
#endif

struct EditDescriptionSheet: View {
    let session: DescriptionEditSession
    let inlineImageLoader: (any InlineImageLoading)?
    let currentDescription: () -> String?
    let checkImageUpload: () async throws -> Void
    let uploadImage: (PickedFile) async throws -> String
    let hapticPresenter: HapticFeedbackPresenting
    /// `nil` offers no task search for links.
    @State var taskLinkPicker: TaskLinkPickerViewModel?
    let onSave: (TaskDescriptionDraft, String?) async throws -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.vikuPalette) private var palette
    @State private var submission = TaskComposerSubmission()
    @State private var imageUpload = TaskComposerSubmission()
    @State private var imageSource: AttachmentSource?
    /// The editor stays paused from the source menu until the picker closes, so the
    /// keyboard returns once, after the image flow ends.
    @State private var isPickingImage = false
    @State private var showsUploadCloseOptions = false
    @State private var closesAfterUpload = false
    @State private var imageInsertion: RichTextEditor.ImageInsertion?
    @State private var pendingImage: PendingImage?
    @State private var imageError: String?
    @State private var loading = LoadingPresentation()
    @State private var draftSaving = LoadingPresentation(
        revealDelay: .milliseconds(1500), minimumVisibleDuration: .milliseconds(1500),
    )
    @State private var isClosingOrDiscarding = false
    @State private var finalization: Finalization?
    @State private var showsCloseOptions = false
    @State private var showsDiscardConfirmation = false
    @State private var restoredDraftDate: Date?
    @State private var errorMessage: String?
    @State private var conflict: DescriptionConflict?
    #if os(iOS)
    @State private var hasPresented = false
    #else
    private let hasPresented = true
    #endif

    private enum PendingImage {
        case file(PickedFile)
        case uploaded(source: String)
    }

    private struct DescriptionConflict {
        let html: String?
    }

    private enum FinalizationAction {
        case close
        case discard
        case save(replacing: String?)
    }

    private struct Finalization {
        let id = UUID()
        let action: FinalizationAction
    }

    private var isLoading: Bool {
        session.phase == .checkingDraft || session.phase == .loadingEditor || session.phase == .replacingDescription
    }

    private var isBusy: Bool {
        submission.isSubmitting || imageUpload.isSubmitting || imageInsertion != nil || isPickingImage
            || finalization != nil || isClosingOrDiscarding || session.phase == .replacingDescription
    }

    /// An upload can stop until its image reaches the editor.
    private var canStopImageUpload: Bool {
        imageUpload.isSubmitting && imageInsertion == nil && !isPickingImage && !closesAfterUpload
            && !submission.isSubmitting && finalization == nil && !isClosingOrDiscarding
    }

    private var canSave: Bool {
        session.phase == .ready && session.hasEdits && !loading.isVisible && !isBusy
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                editorError
                imageStatus
                draftBar
                    .alert(
                        Text("Discard This Draft?", bundle: .module),
                        isPresented: $showsDiscardConfirmation,
                    ) {
                        Button(role: .destructive, action: discardFromEditor) {
                            Text("Discard Draft", bundle: .module)
                        }
                        Button(role: .cancel) {} label: {
                            Text("Keep Editing", bundle: .module)
                        }
                    } message: {
                        Text("This removes your local draft and restores the saved description.", bundle: .module)
                    }
                editorContent
            }
            .background(palette.pageBackground)
            .navigationTitle(Text("Edit Description", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: closeEditor) {
                        Image(systemName: "xmark")
                            .fontWeight(.semibold)
                    }
                    .accessibilityLabel(Text("Cancel", bundle: .module))
                    .disabled(isBusy && !canStopImageUpload)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if submission.showsProgress {
                        ProgressView {
                            Text("Saving description…", bundle: .module)
                        }
                        .labelsHidden()
                    } else {
                        Button {
                            save(replacing: session.originalHTML)
                        } label: {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(
                                    canSave ? AnyShapeStyle(palette.brandForeground) : AnyShapeStyle(.tertiary),
                                )
                        }
                        .prominentBrandButton(palette)
                        .accessibilityLabel(Text("Save", bundle: .module))
                        .disabled(!canSave)
                    }
                }
            }
            .confirmationDialog(
                Text("You Have Unsaved Changes", bundle: .module),
                isPresented: $showsCloseOptions,
                titleVisibility: .visible,
            ) {
                Button(action: keepDraftAndClose) {
                    Text("Keep Draft", bundle: .module)
                }
                Button(role: .destructive) {
                    discard(close: true)
                } label: {
                    Text("Discard Changes", bundle: .module)
                }
                Button(role: .cancel) {} label: {
                    Text("Cancel", bundle: .module)
                }
            }
            .confirmationDialog(
                Text("Image Still Uploading", bundle: .module),
                isPresented: $showsUploadCloseOptions,
                titleVisibility: .visible,
            ) {
                Button(role: .destructive, action: stopImageUploadAndClose) {
                    Text("Stop Upload and Close", bundle: .module)
                }
                Button(role: .cancel) {} label: {
                    Text("Keep Uploading", bundle: .module)
                }
            } message: {
                Text("If you close now, the image won't be added to the description.", bundle: .module)
            }
            .alert(
                Text("Description Changed", bundle: .module),
                isPresented: Binding(
                    get: { conflict != nil },
                    set: {
                        if !$0 {
                            conflict = nil
                        }
                    },
                ),
                presenting: conflict,
            ) { conflict in
                Button(role: .destructive) {
                    save(replacing: conflict.html)
                } label: {
                    Text("Replace Description", bundle: .module)
                }
                Button(role: .cancel) {} label: {
                    Text("Keep Editing", bundle: .module)
                }
            } message: { _ in
                Text("The task has a newer description. Replace it with your draft?", bundle: .module)
            }
        }
        #if os(iOS)
        .background {
            DescriptionSheetAppearance { hasPresented = true }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        #endif
        .modifier(AttachmentSourceModifier(
            source: $imageSource,
            imagesOnly: true,
            onPick: pickImage,
            onReadFailure: {
                isPickingImage = false
                pendingImage = nil
                reportImageError(TaskDetailViewModel.DescriptionImageUploadError.unreadable)
            },
            onCancel: { isPickingImage = false },
        ))
        .presentationDetents([.large])
        .presentationBackground(palette.pageBackground)
        // A swipe could dismiss before the first edit crosses the WebKit bridge.
        .interactiveDismissDisabled()
        .task { await session.loadDraft() }
        .task(id: isLoading) {
            loading.setLoading(isLoading)
            let clock = ContinuousClock()
            while let next = loading.nextUpdate {
                do { try await clock.sleep(until: next) } catch { return }
                guard !Task.isCancelled else { return }
                loading.advance()
            }
        }
        .task(id: isWritingDraft) {
            let writing = isWritingDraft
            draftSaving.setLoading(writing)
            let clock = ContinuousClock()
            while let next = draftSaving.nextUpdate {
                do { try await clock.sleep(until: next) } catch { return }
                guard !Task.isCancelled, isWritingDraft == writing else { return }
                draftSaving.advance()
            }
        }
        .onChange(of: imageUpload.isSubmitting) { _, isSubmitting in
            guard !isSubmitting, closesAfterUpload else { return }
            closesAfterUpload = false
            closeEditor()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                session.persistDraft()
            }
        }
        .onDisappear {
            finalization = nil
            submission.cancel()
            imageUpload.cancel()
        }
    }

    @ViewBuilder
    private var editorError: some View {
        if let errorMessage {
            Text(verbatim: errorMessage)
                .font(VikuFont.callout)
                .foregroundStyle(palette.semanticDangerText)
                .padding(VikuSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var isWritingDraft: Bool {
        session.draftStatus == .saving
    }

    private var displayedDraftStatus: DescriptionEditSession.DraftStatus? {
        if draftSaving.isVisible {
            return .saving
        }
        // Keep the confirmation steady during the grace period for fast writes.
        return isWritingDraft ? .savedLocally : session.draftStatus
    }

    /// The bar always takes the height of its usual messages, so showing or hiding
    /// the status never moves the description.
    private var draftBar: some View {
        let status = displayedDraftStatus
        return ZStack(alignment: .topLeading) {
            Group {
                draftRow(.savedLocally, canDiscard: true)
                if let restoredDraftDate {
                    draftRow(.restored(restoredDraftDate), canDiscard: true)
                }
            }
            .hidden()
            .accessibilityHidden(true)

            if let status {
                draftRow(status, canDiscard: session.draft != nil)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: status != nil)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: session.draft != nil)
        .onChange(of: session.draftStatus, initial: true) { _, status in
            if case let .restored(date) = status {
                restoredDraftDate = date
            }
        }
    }

    private func draftRow(_ status: DescriptionEditSession.DraftStatus, canDiscard: Bool) -> some View {
        let hasWriteIssue = status == .writeFailed || status == .writeConflict
        let stackVertically = hasWriteIssue || dynamicTypeSize.isAccessibilitySize
        let layout = stackVertically
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: VikuSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: VikuSpacing.md))
        return layout {
            HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.xs) {
                Image(systemName: hasWriteIssue ? "exclamationmark.circle" : "iphone")
                    .accessibilityHidden(true)
                draftStatus(status)
            }
            .foregroundStyle(hasWriteIssue ? palette.semanticDangerText : palette.textSecondary)
            if !stackVertically {
                Spacer(minLength: 0)
            }
            if status == .writeFailed {
                Button(action: session.persistDraft) {
                    Text("Retry", bundle: .module)
                }
                .disabled(isBusy)
            }
            if canDiscard {
                Button(role: .destructive) {
                    showsDiscardConfirmation = true
                } label: {
                    Text("Discard Draft", bundle: .module)
                }
                .disabled(isBusy)
            }
        }
        .font(VikuFont.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, VikuSpacing.md)
        .padding(.vertical, VikuSpacing.sm)
    }

    private func draftStatus(_ status: DescriptionEditSession.DraftStatus) -> some View {
        Group {
            switch status {
            case let .restored(updatedAt):
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let age = RelativeTimeFormatter.string(for: updatedAt, relativeTo: context.date)
                    Text("Draft from \(age), unsaved", bundle: .module)
                }
            case .savedLocally:
                Text(verbatim: savedDraftStatus)
            case .saving:
                if session.draft == nil {
                    Text("Removing draft…", bundle: .module)
                } else {
                    Text("Saving draft…", bundle: .module)
                }
            case .writeFailed:
                if session.draft == nil {
                    Text("Couldn't remove the previous draft from this device.", bundle: .module)
                } else {
                    Text("Your latest changes are still here but haven't been saved.", bundle: .module)
                }
            case .writeConflict:
                Text("The draft changed in another editor. Reopen it to continue.", bundle: .module)
            }
        }
        .accessibilityIdentifier("descriptionEditor.draftStatus")
    }

    private var savedDraftStatus: String {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone {
            return String(localized: "Draft saved on this iPhone", bundle: .module)
        }
        #endif
        return String(localized: "Draft saved on this device", bundle: .module)
    }

    private var imagePreviewLoader: RichTextEditor.ImagePreviewLoader? {
        guard let inlineImageLoader else { return nil }
        return { try await inlineImageLoader.imageData(for: $0, variant: .display) }
    }

    private var linkPicker: RichTextEditor.LinkPicker? {
        taskLinkPicker.map { viewModel in
            RichTextEditor.LinkPicker(
                title: String(localized: "Search Tasks", bundle: .module), systemImage: "magnifyingglass",
            ) {
                TaskLinkPicker(viewModel: viewModel)
            }
        }
    }

    private var editorContent: some View {
        let isReplacing = session.phase == .replacingDescription
        let isReady = session.phase == .ready && !loading.isVisible
        let showsConfirmation = showsCloseOptions || showsDiscardConfirmation

        return ZStack {
            if session.phase == .ready || session.phase == .loadingEditor || isReplacing {
                RichTextEditor(
                    document: session.document,
                    placeholder: hasPresented ? String(localized: "Add description...", bundle: .module) : nil,
                    focusesEmptyDocument: hasPresented && isReady && session.focusesEmptyDescription,
                    animatesDocumentReplacement: isReplacing,
                    loadImagePreview: imagePreviewLoader,
                    imageInsertion: imageInsertion,
                    finalizationRequest: finalization?.id,
                    imageMenu: AnyView(AttachmentSourceActions(onSelect: chooseImage)),
                    linkPicker: linkPicker,
                    hapticPresenter: hapticPresenter,
                    onEvent: receiveEditorEvent,
                )
                .id(session.editorInstanceID)
                .opacity(isReplacing || isReady ? 1 : 0)
                .disabled((isBusy && finalization == nil) || showsConfirmation)
                .allowsHitTesting(isReady && !isBusy && !showsConfirmation)
                .accessibilityHidden(!isReady)
            }

            if loading.isVisible {
                ProgressView {
                    Text("Loading description editor…", bundle: .module)
                }
            } else {
                statusContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var statusContent: some View {
        switch session.phase {
        case .draftUnavailable:
            loadFailure(String(localized: "Couldn't load the description draft.", bundle: .module)) {
                Task { await session.loadDraft() }
            }
        case .editorUnavailable:
            loadFailure(
                String(localized: "Couldn't load the description editor.", bundle: .module),
                retry: session.retryEditor,
            )
        case .checkingDraft, .loadingEditor, .replacingDescription, .ready:
            EmptyView()
        }
    }

    private func loadFailure(_ title: String, retry: @escaping () -> Void) -> some View {
        VStack(spacing: VikuSpacing.md) {
            Text(verbatim: title)
                .font(VikuFont.headline)
                .multilineTextAlignment(.center)
            Button(String(localized: "Retry", bundle: .module), action: retry)
                .buttonStyle(.bordered)
        }
        .padding(VikuSpacing.md)
    }

    @ViewBuilder
    private var imageStatus: some View {
        if imageUpload.showsProgress {
            HStack(spacing: VikuSpacing.sm) {
                ProgressView {
                    Text("Uploading image…", bundle: .module)
                }
                if canStopImageUpload {
                    Button(String(localized: "Stop Upload", bundle: .module), action: stopImageUpload)
                }
            }
            .font(VikuFont.footnote)
            .padding(VikuSpacing.sm)
        } else if let imageError {
            HStack(spacing: VikuSpacing.sm) {
                Text(verbatim: imageError)
                    .foregroundStyle(palette.semanticDangerText)
                Spacer(minLength: 0)
                if let pendingImage {
                    Button(String(localized: "Retry", bundle: .module)) {
                        insertImage(pendingImage)
                    }
                    .disabled(isBusy || session.phase != .ready)
                }
            }
            .font(VikuFont.callout)
            .padding(VikuSpacing.md)
        }
    }

    private func chooseImage(_ source: AttachmentSource) {
        guard !isBusy, session.phase == .ready else { return }
        imageUpload.submit {
            do {
                try await checkImageUpload()
                return true
            } catch {
                reportImageError(error)
                return false
            }
        } onSuccess: { canChoose in
            if canChoose {
                isPickingImage = true
                imageSource = source
            }
        }
    }

    private func pickImage(_ load: @escaping @MainActor () async throws -> PickedFile?) async {
        isPickingImage = false
        guard !isBusy, session.phase == .ready else { return }
        imageError = nil
        pendingImage = nil
        imageUpload.submit {
            do {
                guard let file = try await load() else {
                    throw TaskDetailViewModel.DescriptionImageUploadError.unreadable
                }
                try Task.checkCancellation()
                await uploadPickedImage(file)
            } catch {
                reportImageError(error)
            }
            return true
        } onSuccess: { _ in }
    }

    private func insertImage(_ image: PendingImage) {
        guard !isBusy, session.phase == .ready else { return }
        imageError = nil
        switch image {
        case let .file(file):
            imageUpload.submit {
                await uploadPickedImage(file)
                return true
            } onSuccess: { _ in }
        case let .uploaded(source):
            insertUploadedImage(source)
        }
    }

    private func uploadPickedImage(_ file: PickedFile) async {
        pendingImage = .file(file)
        do {
            let source = try await uploadImage(file)
            try Task.checkCancellation()
            pendingImage = .uploaded(source: source)
            insertUploadedImage(source)
        } catch {
            reportImageError(error)
        }
    }

    private func insertUploadedImage(_ source: String) {
        guard session.phase == .ready else {
            reportInsertionFailure()
            return
        }
        imageInsertion = .init(documentID: session.document.id, source: source)
    }

    private func receiveEditorEvent(_ event: RichTextEditor.Event) {
        session.receive(event)
        switch event {
        case let .finalizationFinished(requestID, captured):
            finishFinalization(requestID, captured: captured)
        case let .failed(documentID) where documentID == session.document.id:
            if case .save = finalization?.action {
                hapticPresenter.play(.error)
            }
            finalization = nil
        case let .imageInsertionFinished(requestID, inserted) where requestID == imageInsertion?.id:
            imageInsertion = nil
            if inserted {
                pendingImage = nil
            } else {
                reportInsertionFailure()
            }
        case let .failed(documentID) where documentID == imageInsertion?.documentID:
            imageInsertion = nil
            reportInsertionFailure()
        default:
            break
        }
    }

    private func stopImageUpload() {
        guard canStopImageUpload else { return }
        pendingImage = nil
        imageError = nil
        imageUpload.cancel()
    }

    private func stopImageUploadAndClose() {
        if canStopImageUpload {
            stopImageUpload()
            closesAfterUpload = true
        } else if !imageUpload.isSubmitting {
            // The upload finished while the dialog was open.
            closeEditor()
        }
    }

    private func reportInsertionFailure() {
        imageError = String(localized: "Image uploaded, but it couldn't be inserted.", bundle: .module)
    }

    private func reportImageError(_ error: any Error) {
        guard !Task.isCancelled, !(error is CancellationError) else { return }
        imageError = switch error {
        case TaskDetailViewModel.DescriptionImageUploadError.taskNotSynced:
            String(localized: "Sync this task before inserting images.", bundle: .module)
        case TaskDetailViewModel.DescriptionImageUploadError.unreadable:
            String(localized: "Couldn't read the selected image.", bundle: .module)
        case VikunjaError.offline:
            String(localized: "Connect to insert images.", bundle: .module)
        case let error as TaskAttachmentUploadError:
            error.localizedDescription
        default:
            String(localized: "Couldn't upload the image.", bundle: .module)
        }
    }

    private func closeEditor() {
        if canStopImageUpload {
            showsUploadCloseOptions = true
            return
        }
        guard !isBusy else { return }
        if session.phase == .ready {
            beginFinalization(.close)
        } else {
            closeAfterCheckingDraft()
        }
    }

    private func beginFinalization(_ action: FinalizationAction) {
        errorMessage = nil
        finalization = Finalization(action: action)
    }

    private func finishFinalization(_ requestID: UUID, captured: Bool) {
        guard let request = finalization, request.id == requestID else { return }
        guard captured else {
            if case .save = request.action {
                hapticPresenter.play(.error)
            }
            finalization = nil
            errorMessage = String(localized: "Couldn't finish editing the description. Try again.", bundle: .module)
            return
        }
        switch request.action {
        case .close:
            Task {
                let saved = await session.flushDraft()
                guard finalization?.id == requestID else { return }
                finalization = nil
                if saved {
                    closeAfterCheckingDraft()
                }
            }
        case .discard:
            finalization = nil
            discard(close: false)
        case let .save(expectedHTML):
            finalization = nil
            saveFinalizedDraft(replacing: expectedHTML)
        }
    }

    private func closeAfterCheckingDraft() {
        if session.draft != nil {
            showsCloseOptions = true
        } else if session.hasDraftToRemove {
            discard(close: true)
        } else {
            dismiss()
        }
    }

    private func keepDraftAndClose() {
        guard !isBusy else { return }
        isClosingOrDiscarding = true
        errorMessage = nil
        Task {
            defer { isClosingOrDiscarding = false }
            if await session.flushDraft() {
                dismiss()
            }
        }
    }

    private func discardFromEditor() {
        guard !isBusy else { return }
        if session.phase == .ready {
            beginFinalization(.discard)
        } else {
            discard(close: false)
        }
    }

    private func discard(close: Bool) {
        guard !isBusy else { return }
        isClosingOrDiscarding = true
        errorMessage = nil
        Task {
            defer { isClosingOrDiscarding = false }
            do {
                try await session.discardDraft()
                if close {
                    dismiss()
                } else {
                    session.openSavedDescription(currentDescription())
                }
            } catch TaskDescriptionDraftError.draftChanged {
                if close {
                    dismiss()
                } else {
                    errorMessage = draftErrorMessage(TaskDescriptionDraftError.draftChanged)
                }
            } catch {
                errorMessage = String(localized: "Couldn't discard the description draft.", bundle: .module)
            }
        }
    }

    private func save(replacing expectedHTML: String?) {
        guard canSave else { return }
        beginFinalization(.save(replacing: expectedHTML))
    }

    private func saveFinalizedDraft(replacing expectedHTML: String?) {
        submission.submit { () async -> Result<DescriptionEditSession.SaveOutcome, any Error>? in
            do {
                return try await .success(session.save(replacing: expectedHTML, commit: onSave))
            } catch is CancellationError {
                return nil
            } catch {
                return .failure(error)
            }
        } onSuccess: { result in
            switch result {
            case .success(.draftNotSaved):
                hapticPresenter.play(.error)
            case .success(.unchanged):
                dismiss()
            case let .success(.saved(shouldClose)):
                hapticPresenter.play(.success)
                if shouldClose {
                    dismiss()
                }
            case let .failure(TaskDescriptionDraftError.descriptionChanged(currentHTML)):
                hapticPresenter.play(.error)
                conflict = DescriptionConflict(html: currentHTML)
            case let .failure(error):
                hapticPresenter.play(.error)
                errorMessage = draftErrorMessage(error)
            }
        }
    }

    private func draftErrorMessage(_ error: any Error) -> String {
        if case TaskDescriptionDraftError.draftChanged = error {
            return String(localized: "The draft changed in another editor. Reopen it to continue.", bundle: .module)
        }
        if let error = error as? VikunjaError {
            return error.displayMessage
        }
        return String(localized: "Couldn't save the description draft.", bundle: .module)
    }
}

#if os(iOS)
/// SwiftUI can load the editor while UIKit is still presenting the sheet.
private struct DescriptionSheetAppearance: UIViewControllerRepresentable {
    let onPresented: () -> Void

    func makeUIViewController(context _: Context) -> AppearanceController {
        let controller = AppearanceController()
        controller.onPresented = onPresented
        return controller
    }

    func updateUIViewController(_: AppearanceController, context _: Context) {}

    final class AppearanceController: UIViewController {
        var onPresented: (() -> Void)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            onPresented?()
        }
    }
}
#endif

private extension View {
    /// Fills the button with the theme's brand color.
    @ViewBuilder
    func prominentBrandButton(_ palette: VikuPalette) -> some View {
        if #available(iOS 26, macOS 26, *) {
            buttonStyle(.glassProminent).tint(palette.brand)
        } else {
            buttonStyle(.borderedProminent).tint(palette.brand)
        }
    }
}

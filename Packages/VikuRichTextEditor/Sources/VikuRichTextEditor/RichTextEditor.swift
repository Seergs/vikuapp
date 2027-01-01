import Accessibility
import SwiftUI
import VikuDesignSystem
import VikunjaCore
#if os(iOS)
import UIKit
#endif

/// A visual editor for Vikunja HTML. The caller owns drafts and decides when to save.
@MainActor
public struct RichTextEditor: View {
    /// Keep the ID stable while editing. Supply a new ID to import a different HTML snapshot.
    public struct Document: Sendable {
        public let id: UUID
        public let html: String

        public init(id: UUID = UUID(), html: String) {
            self.id = id
            self.html = html
        }
    }

    /// Resolves an original image reference to bytes for display inside the editor.
    public typealias ImagePreviewLoader = @Sendable (String) async throws -> Data

    public struct ImageInsertion: Sendable {
        public let id = UUID()
        public let documentID: UUID
        public let source: String

        public init(documentID: UUID, source: String) {
            self.documentID = documentID
            self.source = source
        }
    }

    /// Another way to choose a link's address than typing it. The link sheet
    /// offers it as a row and pushes `content`, which reports the chosen
    /// address through the `insertRichTextLink` environment action.
    public struct LinkPicker {
        let title: String
        let systemImage: String
        let content: AnyView

        public init(title: String, systemImage: String, @ViewBuilder content: () -> some View) {
            self.title = title
            self.systemImage = systemImage
            self.content = AnyView(content())
        }
    }

    public enum Event: Sendable, Equatable {
        case ready(documentID: UUID)
        /// True while WebKit has an edit newer than the latest emitted HTML.
        case snapshotPending(documentID: UUID, isPending: Bool)
        /// Emitted for edits only. Initial HTML normalization never emits this event.
        case changed(documentID: UUID, html: String)
        /// The caller can recreate the view with its latest HTML to retry.
        case failed(documentID: UUID)
        case imageInsertionFinished(requestID: UUID, inserted: Bool)
        /// The final edit, if any, is emitted before this acknowledgement.
        case finalizationFinished(requestID: UUID, captured: Bool)
    }

    private let document: Document
    private let placeholder: String?
    private let focusesEmptyDocument: Bool
    private let animatesDocumentReplacement: Bool
    private let loadImagePreview: ImagePreviewLoader?
    private let imageInsertion: ImageInsertion?
    private let finalizationRequest: UUID?
    private let imageMenu: AnyView?
    private let linkPicker: LinkPicker?
    private let hapticPresenter: HapticFeedbackPresenting
    private let onEvent: @MainActor (Event) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.vikuPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.self) private var environment
    @ScaledMetric(relativeTo: .body) private var bodySize = 17.0
    @ScaledMetric(relativeTo: .title2) private var headingSize = 22.0
    @State private var presentation: TiptapEditorState?
    @State private var command: TiptapCommandRequest?
    @State private var commandFailure: TiptapWebView.CommandFailure?
    @State private var linkContext: TiptapLinkContext?
    @State private var linkDocumentID: UUID?
    @State private var showsLinkSheet = false
    @State private var linkRequestPending = false
    @State private var linkResult: TiptapLinkResult?
    @State private var floatingToolbarHeight: CGFloat = 0
    #if os(iOS)
    @State private var bottomExtension: CGFloat = 0
    private enum LayoutSpace { case viewport }
    #endif

    /// Set `finalizationRequest` to capture the last edit and pause editing until the request is cleared.
    public init(
        document: Document,
        placeholder: String? = nil,
        focusesEmptyDocument: Bool = false,
        animatesDocumentReplacement: Bool = false,
        loadImagePreview: ImagePreviewLoader? = nil,
        imageInsertion: ImageInsertion? = nil,
        finalizationRequest: UUID? = nil,
        imageMenu: AnyView? = nil,
        linkPicker: LinkPicker? = nil,
        hapticPresenter: HapticFeedbackPresenting = NoopHapticFeedback(),
        onEvent: @escaping @MainActor (Event) -> Void,
    ) {
        self.document = document
        self.placeholder = placeholder
        self.focusesEmptyDocument = focusesEmptyDocument
        self.animatesDocumentReplacement = animatesDocumentReplacement
        self.loadImagePreview = loadImagePreview
        self.imageInsertion = imageInsertion
        self.finalizationRequest = finalizationRequest
        self.imageMenu = imageMenu
        self.linkPicker = linkPicker
        self.hapticPresenter = hapticPresenter
        self.onEvent = onEvent
    }

    public var body: some View {
        let toolbarState = activeToolbarState
        let showsFormatPanel = toolbarState?.toolbarMode == .format
        let toolbarOcclusion = toolbarState != nil && !showsFormatPanel ? floatingToolbarHeight : 0
        #if os(iOS)
        let bottomOcclusion = showsFormatPanel ? 0 : bottomExtension + toolbarOcclusion
        #else
        let bottomOcclusion = toolbarOcclusion
        #endif
        TiptapWebView(
            configuration: TiptapConfiguration(
                palette: palette, environment: environment, bodySize: bodySize, headingSize: headingSize,
                isEditable: isEnabled, placeholder: placeholder,
                bottomOcclusion: bottomOcclusion,
            ),
            command: command,
            imageInsertion: imageInsertion,
            finalizationRequest: finalizationRequest,
            document: document,
            focusesEmptyDocument: focusesEmptyDocument,
            animatesDocumentReplacement: animatesDocumentReplacement && !reduceMotion,
            loadImagePreview: loadImagePreview,
            hapticPresenter: hapticPresenter,
            onUpdate: receive,
        )
        .background(palette.pageBackground)
        #if os(iOS)
        // Reserve the home-indicator clearance inside the scrollable document.
        .onGeometryChange(for: CGFloat.self) { geometry in
            guard let viewport = geometry.bounds(of: .named(LayoutSpace.viewport)) else { return 0 }
            return ceil(max(0, geometry.size.height - viewport.maxY))
        } action: { bottomExtension = $0 }
        .ignoresSafeArea(showsFormatPanel ? [] : .container, edges: .bottom)
        .coordinateSpace(.named(LayoutSpace.viewport))
        #endif
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showsFormatPanel, let toolbarState {
                toolbar(for: toolbarState)
            }
        }
        .overlay(alignment: .bottom) {
            if !showsFormatPanel, let toolbarState {
                toolbar(for: toolbarState)
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: {
                        floatingToolbarHeight = $0
                    }
            }
        }
        .onChange(of: document.id) {
            command = nil
            commandFailure = nil
            linkRequestPending = false
            showsLinkSheet = false
        }
        .sheet(isPresented: $showsLinkSheet, onDismiss: resumeAfterLink) {
            if let linkContext {
                TiptapLinkSheet(
                    context: linkContext, result: $linkResult, picker: linkPicker, isSubmitting: linkRequestPending,
                ) {
                    showsLinkSheet = false
                } onSubmit: { url, label in
                    linkRequestPending = true
                    send(.finishLink(url: url, label: label))
                }
            }
        }
    }

    private func send(_ formatting: TiptapFormattingCommand) {
        commandFailure = nil
        command = TiptapCommandRequest(documentID: document.id, command: formatting)
    }

    private func resumeAfterLink() {
        if linkDocumentID == document.id {
            send(.resumeAfterLink)
        }
        linkDocumentID = nil
        linkContext = nil
        linkResult = nil
    }

    private func toolbar(for state: TiptapEditorState) -> some View {
        TiptapFormattingBar(state: state, imageMenu: imageMenu, hapticPresenter: hapticPresenter) { formatting in
            if formatting == .beginLink {
                linkRequestPending = true
            }
            send(formatting)
        }
        .disabled(finalizationRequest != nil || linkRequestPending || showsLinkSheet)
        .overlay(alignment: .top) {
            if let commandFailure {
                Text(verbatim: failureMessage(for: commandFailure))
                    .font(VikuFont.footnote)
                    .foregroundStyle(palette.semanticDangerText)
                    .padding(VikuSpacing.sm)
                    .background(palette.cardBackground, in: .rect(cornerRadius: VikuRadius.sm))
                    .fixedSize(horizontal: false, vertical: true)
                    .alignmentGuide(.top) { $0[.bottom] + VikuSpacing.xs }
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, VikuSpacing.md)
        .padding(.vertical, VikuSpacing.sm)
    }

    private func failureMessage(for failure: TiptapWebView.CommandFailure) -> String {
        switch failure {
        case .formatting:
            String(localized: "Could not apply formatting.", bundle: .module)
        case .tableAction:
            String(localized: "Could not apply the table action. Select the cell again and retry.", bundle: .module)
        }
    }

    private var activeToolbarState: TiptapEditorState? {
        guard isEnabled, let presentation, presentation.documentID == document.id else { return nil }
        #if os(iOS)
        guard presentation.toolbarActive || presentation.formatPanelOpen else { return nil }
        #endif
        return presentation
    }

    private func receive(_ update: TiptapWebView.Update) {
        switch update {
        case let .presentation(state):
            if presentation != state {
                presentation = state
            }
        case let .event(event):
            if case .failed = event {
                presentation = nil
                linkRequestPending = false
                showsLinkSheet = false
            }
            onEvent(event)
        case let .linkBegan(context):
            linkRequestPending = false
            if let context, finalizationRequest == nil, isEnabled {
                linkContext = context
                linkDocumentID = document.id
                showsLinkSheet = true
            } else if context == nil {
                receive(.commandFailure(.formatting))
            }
        case let .linkFinished(result):
            linkRequestPending = false
            linkResult = result
            if result == .applied {
                if let linkContext, linkContext.href == nil {
                    hapticPresenter.play(.selection)
                }
                showsLinkSheet = false
            }
        case let .commandFailure(failure):
            commandFailure = failure
            if let failure {
                AccessibilityNotification.Announcement(failureMessage(for: failure)).post()
            }
        }
    }
}

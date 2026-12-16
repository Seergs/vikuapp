import SwiftUI
import VikuDesignSystem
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

    public enum Event: Sendable, Equatable {
        case ready(documentID: UUID)
        /// Emitted for edits only. Initial HTML normalization never emits this event.
        case changed(documentID: UUID, html: String)
        /// The caller can recreate the view with its latest HTML to retry.
        case failed(documentID: UUID)
        case imageInsertionFinished(requestID: UUID, inserted: Bool)
    }

    private let document: Document
    private let placeholder: String?
    private let focusesEmptyDocument: Bool
    private let animatesDocumentReplacement: Bool
    private let loadImagePreview: ImagePreviewLoader?
    private let imageInsertion: ImageInsertion?
    private let imageMenu: AnyView?
    private let onEvent: @MainActor (Event) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.vikuPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.self) private var environment
    @ScaledMetric(relativeTo: .body) private var bodySize = 17.0
    @ScaledMetric(relativeTo: .title2) private var headingSize = 22.0
    @State private var presentation: TiptapEditorState?
    @State private var command: TiptapCommandRequest?
    @State private var commandFailed = false
    @State private var floatingToolbarHeight: CGFloat = 0
    #if os(iOS)
    @State private var bottomExtension: CGFloat = 0
    @State private var keyboardOverlap: CGFloat = 0
    private enum LayoutSpace { case viewport }
    #endif

    public init(
        document: Document,
        placeholder: String? = nil,
        focusesEmptyDocument: Bool = false,
        animatesDocumentReplacement: Bool = false,
        loadImagePreview: ImagePreviewLoader? = nil,
        imageInsertion: ImageInsertion? = nil,
        imageMenu: AnyView? = nil,
        onEvent: @escaping @MainActor (Event) -> Void,
    ) {
        self.document = document
        self.placeholder = placeholder
        self.focusesEmptyDocument = focusesEmptyDocument
        self.animatesDocumentReplacement = animatesDocumentReplacement
        self.loadImagePreview = loadImagePreview
        self.imageInsertion = imageInsertion
        self.imageMenu = imageMenu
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
            document: document,
            focusesEmptyDocument: focusesEmptyDocument,
            animatesDocumentReplacement: animatesDocumentReplacement && !reduceMotion,
            loadImagePreview: loadImagePreview,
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
        .safeAreaInset(edge: .bottom, spacing: showsFormatPanel ? nil : 0) {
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
        #if os(iOS)
        .padding(.bottom, keyboardOverlap)
        .background {
            EditorKeyboardOverlap { keyboardOverlap = $0 }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        #endif
        .onChange(of: document.id) {
            command = nil
            commandFailed = false
        }
    }

    private func toolbar(for state: TiptapEditorState) -> some View {
        VStack(spacing: VikuSpacing.xs) {
            if commandFailed {
                Text("Could not apply formatting.", bundle: .module)
                    .font(VikuFont.footnote)
                    .foregroundStyle(palette.semanticDangerText)
            }
            TiptapFormattingBar(state: state, imageMenu: imageMenu) { formatting in
                commandFailed = false
                command = TiptapCommandRequest(documentID: document.id, command: formatting)
            }
        }
        .padding(.horizontal, VikuSpacing.md)
        .padding(.vertical, VikuSpacing.sm)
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
            }
            onEvent(event)
        case .commandFailed:
            commandFailed = true
        }
    }
}

#if os(iOS)
private struct EditorKeyboardOverlap: UIViewRepresentable {
    let onChange: (CGFloat) -> Void

    func makeUIView(context _: Context) -> LayoutView {
        LayoutView()
    }

    func updateUIView(_ view: LayoutView, context _: Context) {
        view.onChange = onChange
    }

    final class LayoutView: UIView {
        var onChange: ((CGFloat) -> Void)?
        private let overlapView = UIView()
        private var reportedHeight: CGFloat = 0

        init() {
            super.init(frame: .zero)
            keyboardLayoutGuide.usesBottomSafeArea = false
            overlapView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(overlapView)
            NSLayoutConstraint.activate([
                overlapView.leadingAnchor.constraint(equalTo: leadingAnchor),
                overlapView.widthAnchor.constraint(equalToConstant: 0),
                overlapView.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
                overlapView.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            nil
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            // Only reserve the part that SwiftUI's existing safe area hasn't avoided.
            let height = max(0, overlapView.bounds.height)
            guard height != reportedHeight else { return }
            reportedHeight = height
            Task { @MainActor [weak self] in
                guard let self, reportedHeight == height else { return }
                onChange?(height)
            }
        }
    }
}
#endif

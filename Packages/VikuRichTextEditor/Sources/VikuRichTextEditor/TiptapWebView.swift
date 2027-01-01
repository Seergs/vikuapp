import SwiftUI
import VikunjaCore
import WebKit

@MainActor
struct TiptapWebView {
    enum Update {
        case presentation(TiptapEditorState)
        case event(RichTextEditor.Event)
        case linkBegan(TiptapLinkContext?)
        case linkFinished(TiptapLinkResult)
        case commandFailure(CommandFailure?)
    }

    enum CommandFailure: Equatable {
        case formatting
        case tableAction
    }

    let configuration: TiptapConfiguration
    let command: TiptapCommandRequest?
    var imageInsertion: RichTextEditor.ImageInsertion?
    var finalizationRequest: UUID?
    let document: RichTextEditor.Document
    var focusesEmptyDocument = false
    var animatesDocumentReplacement = false
    var loadImagePreview: RichTextEditor.ImagePreviewLoader?
    let hapticPresenter: HapticFeedbackPresenting
    let onUpdate: (Update) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            configuration: configuration,
            document: document,
            loadImagePreview: loadImagePreview,
            hapticPresenter: hapticPresenter,
            onUpdate: onUpdate,
        )
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
        private var configuration: TiptapConfiguration
        private var document: RichTextEditor.Document
        private var loadImagePreview: RichTextEditor.ImagePreviewLoader?
        private var hapticPresenter: HapticFeedbackPresenting
        private var onUpdate: (Update) -> Void
        private var animatesDocumentReplacement = false
        private var configured = false
        private var stopped = false
        private var loadingDocumentID: UUID?
        private var readyDocumentID: UUID?
        private var lastToolbarCommandID: UUID?
        private var latestCommandID: UUID?
        private var lastImageInsertionID: UUID?
        private var finalizationRequest: UUID?
        private var lastFinalizationID: UUID?
        private var latestRevision = 0
        private var latestEditRevision = 0
        private var hasPendingSnapshot: Bool {
            latestEditRevision > latestRevision
        }

        private var pendingCommands: Set<UUID> = []
        private var requestedInitialFocus = false
        private var editorState: TiptapEditorState?
        private let tableControls = TiptapTableControls()

        init(
            configuration: TiptapConfiguration,
            document: RichTextEditor.Document,
            loadImagePreview: RichTextEditor.ImagePreviewLoader?,
            hapticPresenter: HapticFeedbackPresenting,
            onUpdate: @escaping (Update) -> Void,
        ) {
            self.configuration = configuration
            self.document = document
            self.loadImagePreview = loadImagePreview
            self.hapticPresenter = hapticPresenter
            self.onUpdate = onUpdate
        }

        func makeWebView() -> WKWebView {
            let settings = WKWebViewConfiguration()
            settings.websiteDataStore = .nonPersistent()
            settings.userContentController.add(self, name: "editorState")
            settings.userContentController.add(self, name: "editorFeedback")
            settings.userContentController.add(self, name: "editorSnapshot")
            settings.userContentController.add(self, name: "editorTableControls")
            settings.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "editorImage")
            settings.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "editorCopyCode")
            #if os(iOS)
            let webView = EditorWebView(frame: .zero, configuration: settings)
            webView.tintColor = UIColor(cgColor: configuration.brand.cgColor)
            webView.observeKeyboard()
            webView.isOpaque = false
            webView.backgroundColor = .clear
            #else
            let webView = WKWebView(frame: .zero, configuration: settings)
            #endif
            webView.navigationDelegate = self
            if let url = TiptapAssets.indexURL {
                webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            } else {
                Task { self.failBridge() }
            }
            return webView
        }

        func update(_ webView: WKWebView, with view: TiptapWebView) {
            onUpdate = view.onUpdate
            hapticPresenter = view.hapticPresenter
            loadImagePreview = view.loadImagePreview
            document = view.document
            animatesDocumentReplacement = view.animatesDocumentReplacement
            #if os(iOS)
            if configuration.brand != view.configuration.brand {
                webView.tintColor = UIColor(cgColor: view.configuration.brand.cgColor)
            }
            #endif
            let themeChanged = configuration != view.configuration
            let becameEditable = !configuration.isEditable && view.configuration.isEditable
            configuration = view.configuration
            let endedFinalization = finalizationRequest != nil && view.finalizationRequest == nil
            finalizationRequest = view.finalizationRequest
            guard configured, !stopped else { return }

            if finalizationRequest == nil, themeChanged || endedFinalization {
                if !configuration.isEditable {
                    tableControls.remove()
                }
                configure(webView)
                if becameEditable {
                    resumeEditing(in: webView)
                }
            }
            loadDocument(webView)
            if finalizationRequest == nil, view.focusesEmptyDocument, configuration.isEditable,
               document.id == readyDocumentID,
               !requestedInitialFocus {
                requestedInitialFocus = true
                focusEmptyDocument(in: webView)
            }
            insertImage(view.imageInsertion, in: webView)
            sendCommand(view.command, in: webView)
            finalizeDocumentIfReady(in: webView)
        }

        private func sendCommand(_ command: TiptapCommandRequest?, in webView: WKWebView) {
            guard let command, command.documentID == readyDocumentID,
                  command.documentID == document.id, command.id != lastToolbarCommandID
            else { return }
            lastToolbarCommandID = command.id
            latestCommandID = command.id
            var script = "return window.editorBridge.execute(command, documentID, value)"
            var arguments: [String: Any] = ["documentID": command.documentID.uuidString, "value": NSNull()]
            switch command.command {
            case let .button(button):
                arguments["command"] = button.rawValue
            case let .blockStyle(style):
                arguments["command"] = "setBlockStyle"
                arguments["value"] = style.rawValue
            case let .codeLanguage(language):
                arguments["command"] = "setCodeLanguage"
                arguments["value"] = language as Any? ?? NSNull()
            case .openFormatPanel:
                arguments["command"] = "openFormatPanel"
            case .closeFormatPanel:
                arguments["command"] = "closeFormatPanel"
                #if os(iOS)
                webView.becomeFirstResponder()
                #endif
            case .beginLink:
                script = "return window.editorBridge.beginLink(documentID)"
            case let .finishLink(url, label):
                script = "return window.editorBridge.finishLink(documentID, url, label)"
                arguments["url"] = url as Any? ?? NSNull()
                arguments["label"] = label
            case .resumeAfterLink:
                resumeEditing(in: webView, afterLink: true)
                return
            }
            pendingCommands.insert(command.id)
            webView.callAsyncJavaScript(
                script, arguments: arguments,
                in: nil, in: .page,
            ) { [weak self, weak webView] result in
                guard let self, let webView, !stopped else { return }
                let value = try? result.get()
                switch command.command {
                case .beginLink, .finishLink:
                    pendingCommands.remove(command.id)
                    if command.documentID == document.id, command.id == lastToolbarCommandID {
                        if command.command == .beginLink {
                            onUpdate(.linkBegan(TiptapLinkContext(value)))
                        } else {
                            let outcome = (value as? String).flatMap(TiptapLinkResult.init(rawValue:))
                            onUpdate(.linkFinished(outcome ?? .unavailable))
                        }
                    }
                    finalizeDocumentIfReady(in: webView)
                default:
                    finishCommand(
                        command.id, documentID: command.documentID, failure: .formatting,
                        applied: value as? Bool == true, in: webView,
                    )
                }
            }
        }

        private func finishCommand(
            _ id: UUID, documentID: UUID, failure: CommandFailure, applied: Bool, in webView: WKWebView,
        ) {
            guard !stopped else { return }
            pendingCommands.remove(id)
            if documentID == document.id, id == latestCommandID {
                onUpdate(.commandFailure(applied ? nil : failure))
            }
            finalizeDocumentIfReady(in: webView)
        }

        private func finalizeDocumentIfReady(in webView: WKWebView) {
            guard let request = finalizationRequest, request != lastFinalizationID,
                  pendingCommands.isEmpty, document.id == readyDocumentID
            else { return }
            lastFinalizationID = request
            tableControls.remove()
            let id = document.id
            webView.callAsyncJavaScript(
                "return await window.editorBridge.finalizeDocument(documentID)",
                arguments: ["documentID": id.uuidString], in: nil, in: .page,
            ) { [weak self] result in
                guard let self, !stopped, id == document.id, request == finalizationRequest else { return }
                let captured = snapshot(from: result).map { snapshot in
                    guard snapshot.revision >= max(latestRevision, latestEditRevision) else { return false }
                    receive(snapshot)
                    return true
                } ?? false
                onUpdate(.event(.finalizationFinished(requestID: request, captured: captured)))
            }
        }

        private func snapshot(from result: Result<Any, any Error>) -> TiptapDocumentSnapshot? {
            guard let value = (try? result.get()) as? [String: Any] else { return nil }
            return TiptapDocumentSnapshot(value)
        }

        private func receive(_ snapshot: TiptapDocumentSnapshot) {
            guard snapshot.revision > latestRevision else { return }
            let wasPending = hasPendingSnapshot
            latestRevision = snapshot.revision
            onUpdate(.event(.changed(documentID: document.id, html: snapshot.html)))
            if wasPending, !hasPendingSnapshot {
                onUpdate(.event(.snapshotPending(documentID: document.id, isPending: false)))
            }
        }

        private func insertImage(_ request: RichTextEditor.ImageInsertion?, in webView: WKWebView) {
            guard let request, request.documentID == document.id,
                  request.documentID == readyDocumentID, request.id != lastImageInsertionID
            else { return }

            lastImageInsertionID = request.id
            webView.callAsyncJavaScript(
                "return window.editorBridge.insertImage(documentID, source)",
                arguments: ["documentID": request.documentID.uuidString, "source": request.source],
                in: nil, in: .page,
            ) { [weak self] result in
                guard let self, !stopped, request.documentID == document.id,
                      request.id == lastImageInsertionID
                else { return }

                let snapshot = snapshot(from: result)
                if let snapshot {
                    receive(snapshot)
                }
                onUpdate(.event(.imageInsertionFinished(requestID: request.id, inserted: snapshot != nil)))
            }
        }

        /// A caller disables the editor while a picker, dialog or upload covers it. Return
        /// the keyboard and caret afterward when the person was writing.
        private func resumeEditing(in webView: WKWebView, afterLink: Bool = false) {
            #if os(iOS)
            let id = document.id
            if let editorView = webView as? EditorWebView {
                // UIKit can't make the editor first responder while a picker is still dismissing.
                editorView.whenUncovered { [weak self, weak webView] in
                    guard let self, let webView, document.id == id else { return }
                    performResume(in: webView, afterLink: afterLink)
                }
                return
            }
            #endif
            performResume(in: webView, afterLink: afterLink)
        }

        private func performResume(in webView: WKWebView, afterLink: Bool) {
            guard !stopped, configuration.isEditable, finalizationRequest == nil,
                  let editorState, editorState.documentID == document.id,
                  editorState.documentID == readyDocumentID, editorState.toolbarActive
            else { return }

            #if os(iOS)
            if !editorState.formatPanelOpen {
                webView.becomeFirstResponder()
            }
            #endif
            webView.callAsyncJavaScript(
                "window.editorBridge[method]?.(documentID)",
                arguments: [
                    "documentID": document.id.uuidString,
                    "method": afterLink ? "resumeAfterLink" : "resumeEditing",
                ],
                in: nil, in: .page, completionHandler: nil,
            )
        }

        private func focusEmptyDocument(in webView: WKWebView) {
            guard let editorState, editorState.documentID == document.id,
                  editorState.isEmpty == true, !editorState.focused
            else { return }

            #if os(iOS)
            // UIKit needs to be ready to receive input before WebKit focuses the editable element.
            webView.becomeFirstResponder()
            #endif
            webView.callAsyncJavaScript(
                "window.editorBridge.focusEmptyDocument?.(documentID)",
                arguments: ["documentID": document.id.uuidString],
                in: nil, in: .page, completionHandler: nil,
            )
        }

        func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !stopped, message.frameInfo.isMainFrame, let webView = message.webView,
                  webView.url == TiptapAssets.indexURL
            else { return }

            if message.name == "editorFeedback" {
                guard configuration.isEditable, readyDocumentID == document.id,
                      let body = message.body as? [String: String],
                      let id = body["documentID"], UUID(uuidString: id) == document.id
                else { return }
                switch body["action"] {
                case "checklistToggled", "tableAxisInserted": hapticPresenter.play(.light)
                case "markdownShortcutConverted": hapticPresenter.play(.selection)
                case "tableContentRemoved": hapticPresenter.play(.medium)
                default: break
                }
                return
            }
            if message.name == "editorSnapshot" {
                guard loadingDocumentID == document.id, readyDocumentID == document.id,
                      let body = message.body as? [String: Any],
                      let id = body["documentID"] as? String, UUID(uuidString: id) == document.id,
                      let snapshot = TiptapDocumentSnapshot(body)
                else { return }
                receive(snapshot)
                return
            }
            guard let data = try? JSONSerialization.data(withJSONObject: message.body) else { return }
            if message.name == "editorTableControls" {
                receiveTableControls(data, in: webView)
            } else {
                receiveEditorState(data, in: webView)
            }
        }

        private func receiveEditorState(_ data: Data, in webView: WKWebView) {
            guard var state = try? JSONDecoder().decode(TiptapEditorState.self, from: data),
                  state.documentID == document.id, state.documentID == loadingDocumentID
            else { return }

            let editRevision = state.editRevision
            state.editRevision = nil
            #if os(iOS)
            if let editorView = webView as? EditorWebView {
                editorView.updateEditingState(focused: state.focused, formatPanelOpen: state.formatPanelOpen)
                if editRevision != nil {
                    editorView.recordEditedCaret(top: state.editedCaretTop)
                }
            }
            #endif
            state.editedCaretTop = nil
            editorState = state
            if readyDocumentID != state.documentID {
                readyDocumentID = state.documentID
                onUpdate(.event(.ready(documentID: state.documentID)))
            }
            onUpdate(.presentation(state))
            if let editRevision, editRevision > latestEditRevision {
                let wasPending = hasPendingSnapshot
                latestEditRevision = editRevision
                if !wasPending, hasPendingSnapshot {
                    onUpdate(.event(.snapshotPending(documentID: document.id, isPending: true)))
                }
            }
        }

        private func receiveTableControls(_ data: Data, in webView: WKWebView) {
            guard configuration.isEditable, finalizationRequest == nil,
                  let state = try? JSONDecoder().decode(TiptapTableControlState.self, from: data),
                  state.documentID == document.id, state.documentID == loadingDocumentID
            else { return }
            tableControls.update(state, in: webView) { [weak self, weak webView] axis, action, requestID in
                guard let self, let webView else { return }
                executeTableAction(
                    axis, action: action, requestID: requestID, documentID: state.documentID, in: webView,
                )
            }
        }

        func executeTableAction(
            _ axis: TiptapTableAxis, action: TiptapTableAction, requestID: Int, documentID: UUID, in webView: WKWebView,
        ) {
            guard !stopped, configuration.isEditable, finalizationRequest == nil,
                  documentID == document.id, documentID == readyDocumentID
            else { return }
            let commandID = UUID()
            latestCommandID = commandID
            pendingCommands.insert(commandID)
            webView.callAsyncJavaScript(
                "return window.editorBridge.executeTableAction(documentID, requestID, axis, action)",
                arguments: [
                    "documentID": documentID.uuidString, "requestID": requestID,
                    "axis": axis.rawValue, "action": action.rawValue,
                ],
                in: nil, in: .page,
            ) { [weak self, weak webView] result in
                guard let self, let webView else { return }
                finishCommand(
                    commandID, documentID: documentID, failure: .tableAction,
                    applied: (try? result.get()) as? Bool == true, in: webView,
                )
            }
        }

        func userContentController(
            _: WKUserContentController,
            didReceive message: WKScriptMessage,
            replyHandler: @escaping @MainActor (Any?, String?) -> Void,
        ) {
            guard !stopped, message.frameInfo.isMainFrame, message.webView?.url == TiptapAssets.indexURL else {
                replyHandler(nil, nil)
                return
            }
            if message.name == "editorCopyCode" {
                guard let body = message.body as? [String: String], let text = body["text"],
                      let id = body["documentID"].flatMap(UUID.init(uuidString:)),
                      id == document.id, id == readyDocumentID
                else {
                    replyHandler(false, nil)
                    return
                }
                #if os(iOS)
                UIPasteboard.general.string = text
                replyHandler(true, nil)
                #else
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                replyHandler(pasteboard.setString(text, forType: .string), nil)
                #endif
                return
            }
            guard message.name == "editorImage",
                  let source = message.body as? String, let loadImagePreview
            else {
                replyHandler(nil, nil)
                return
            }
            Task { [weak self] in
                guard let data = try? await loadImagePreview(source), self?.stopped == false else {
                    replyHandler(nil, nil)
                    return
                }
                let preview = await TiptapImagePreview.dataURL(from: data)
                replyHandler(self?.stopped == false ? preview : nil, nil)
            }
        }

        func webView(_ webView: WKWebView, didFinish _: WKNavigation?) {
            configure(webView)
        }

        private func configure(_ webView: WKWebView) {
            let requestedConfiguration = configuration
            webView.callAsyncJavaScript(
                "window.editorBridge.configure(configuration)",
                arguments: requestedConfiguration.arguments, in: nil, in: .page,
            ) { [weak self, weak webView] result in
                guard let self, let webView, !stopped else { return }
                switch result {
                case .failure:
                    failBridge()
                case .success where !configured:
                    configured = true
                    if requestedConfiguration != configuration {
                        configure(webView)
                    }
                    loadDocument(webView)
                case .success:
                    break
                }
            }
        }

        private func loadDocument(_ webView: WKWebView) {
            guard document.id != loadingDocumentID else { return }
            let id = document.id
            tableControls.remove()
            loadingDocumentID = id
            readyDocumentID = nil
            latestRevision = 0
            latestEditRevision = 0
            webView.callAsyncJavaScript(
                "await window.editorBridge.loadDocument(html, documentID, animate)",
                arguments: ["html": document.html, "documentID": id.uuidString, "animate": animatesDocumentReplacement],
                in: nil, in: .page,
            ) { [weak self] result in
                guard let self, !stopped, document.id == id, case .failure = result else { return }
                readyDocumentID = nil
                onUpdate(.event(.failed(documentID: id)))
            }
        }

        private func failBridge() {
            guard !stopped else { return }
            stopped = true
            tableControls.remove()
            onUpdate(.event(.failed(documentID: document.id)))
        }

        func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation?, withError _: any Error) {
            failBridge()
        }

        func webView(_: WKWebView, didFail _: WKNavigation?, withError _: any Error) {
            failBridge()
        }

        func webViewWebContentProcessDidTerminate(_: WKWebView) {
            failBridge()
        }

        func webView(
            _: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void,
        ) {
            let isEditorPage = navigationAction.request.url == TiptapAssets.indexURL
            decisionHandler(isEditorPage && navigationAction.targetFrame?.isMainFrame == true ? .allow : .cancel)
        }

        func detach(_ webView: WKWebView) {
            stopped = true
            tableControls.remove()
            webView.navigationDelegate = nil
            webView.stopLoading()
            let controller = webView.configuration.userContentController
            controller.removeScriptMessageHandler(forName: "editorState")
            controller.removeScriptMessageHandler(forName: "editorFeedback")
            controller.removeScriptMessageHandler(forName: "editorSnapshot")
            controller.removeScriptMessageHandler(forName: "editorTableControls")
            controller.removeScriptMessageHandler(forName: "editorImage", contentWorld: .page)
            controller.removeScriptMessageHandler(forName: "editorCopyCode", contentWorld: .page)
        }
    }
}

#if os(iOS)
private final class EditorWebView: WKWebView {
    private let emptyAccessoryView = UIView(frame: .zero)
    private var keyboardScrollObservation: NSKeyValueObservation?
    private var previousWritingFrame: CGRect?
    private var editedCaret: (top: CGFloat, scrollOffset: CGFloat)?
    private var editorFocused = false
    private var formatPanelOpen = false

    /// Viku's formatting toolbar already provides a keyboard dismissal action.
    override var inputAccessoryView: UIView? {
        emptyAccessoryView
    }

    /// Runs `action` once no presented controller covers the editor, or gives up after
    /// a short wait so a stale request never steals focus later.
    func whenUncovered(attempts: Int = 40, _ action: @escaping @MainActor () -> Void) {
        guard let window else { return }
        var top = window.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        guard let top else { return }
        let settled = isDescendant(of: top.view) && !top.isBeingPresented && !top.isBeingDismissed
            && top.transitionCoordinator == nil
        if settled {
            action()
        } else if let coordinator = top.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                self?.whenUncovered(attempts: attempts - 1, action)
            }
        } else if attempts > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.whenUncovered(attempts: attempts - 1, action)
            }
        }
    }

    override func layoutSubviews() {
        let previousOffset = scrollView.contentOffset
        super.layoutSubviews()
        let previousFrame = previousWritingFrame
        let writingFrame = window.map { convert(bounds, to: $0) }
        previousWritingFrame = writingFrame
        guard editorFocused || formatPanelOpen, !scrollView.isTracking, !scrollView.isDecelerating,
              let writingFrame, let previousFrame,
              abs(writingFrame.maxY - previousFrame.maxY) < 1,
              let editedCaret
        else { return }

        // Compensate for space added or removed above the editor while its bottom stays put.
        let headerDelta = writingFrame.minY - previousFrame.minY
        let previousCaretTop = editedCaret.top - (previousOffset.y - editedCaret.scrollOffset)
        guard headerDelta != 0, previousCaretTop >= max(0, headerDelta),
              previousCaretTop < previousFrame.height
        else { return }
        let minimumOffset = -scrollView.adjustedContentInset.top
        let maximumOffset = max(
            minimumOffset,
            scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom,
        )
        let anchoredOffset = max(minimumOffset, min(maximumOffset, previousOffset.y + headerDelta))
        let currentOffset = scrollView.contentOffset.y
        let adjustedOffset = headerDelta > 0 ? max(currentOffset, anchoredOffset) : min(currentOffset, anchoredOffset)
        if adjustedOffset != currentOffset {
            scrollView.contentOffset.y = adjustedOffset
        }
    }

    func updateEditingState(focused: Bool, formatPanelOpen: Bool) {
        editorFocused = focused
        self.formatPanelOpen = formatPanelOpen
        if !focused {
            endKeyboardOpening()
        }
        if !focused, !formatPanelOpen {
            editedCaret = nil
        }
    }

    func recordEditedCaret(top: CGFloat?) {
        editedCaret = top.map { ($0 * scrollView.zoomScale, scrollView.contentOffset.y) }
    }

    func observeKeyboard() {
        let notifications = NotificationCenter.default
        notifications.addObserver(
            self, selector: #selector(keyboardWillShow),
            name: UIResponder.keyboardWillShowNotification, object: nil,
        )
        for notification in [UIResponder.keyboardDidShowNotification, UIResponder.keyboardWillHideNotification] {
            notifications.addObserver(self, selector: #selector(endKeyboardOpening), name: notification, object: nil)
        }
    }

    @objc private func keyboardWillShow() {
        guard window != nil, editorFocused, keyboardScrollObservation == nil else { return }
        let initialOffset = scrollView.contentOffset.y
        keyboardScrollObservation = scrollView.observe(\.contentOffset) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.preserveScrollOffset(from: initialOffset)
            }
        }
    }

    /// The keyboard can cover text lower on the page. Reopening it should not pull
    /// already visible text down from its existing position.
    private func preserveScrollOffset(from initialOffset: CGFloat) {
        guard editorFocused, !scrollView.isTracking, !scrollView.isDecelerating,
              scrollView.contentOffset.y < initialOffset - 1
        else { return }
        scrollView.contentOffset.y = initialOffset
    }

    @objc private func endKeyboardOpening() {
        keyboardScrollObservation = nil
    }
}

extension TiptapWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        context.coordinator.makeWebView()
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.update(webView, with: self)
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.detach(webView)
    }
}
#else
extension TiptapWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView {
        context.coordinator.makeWebView()
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.update(webView, with: self)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.detach(webView)
    }
}
#endif

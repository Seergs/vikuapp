import SwiftUI
import WebKit

@MainActor
struct TiptapWebView {
    enum Update {
        case presentation(TiptapEditorState)
        case event(RichTextEditor.Event)
        case commandFailed
    }

    let configuration: TiptapConfiguration
    let command: TiptapCommandRequest?
    var imageInsertion: RichTextEditor.ImageInsertion?
    let document: RichTextEditor.Document
    var focusesEmptyDocument = false
    var animatesDocumentReplacement = false
    var loadImagePreview: RichTextEditor.ImagePreviewLoader?
    let onUpdate: (Update) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            configuration: configuration,
            document: document,
            loadImagePreview: loadImagePreview,
            onUpdate: onUpdate,
        )
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
        private var configuration: TiptapConfiguration
        private var document: RichTextEditor.Document
        private var loadImagePreview: RichTextEditor.ImagePreviewLoader?
        private var onUpdate: (Update) -> Void
        private var animatesDocumentReplacement = false
        private var configured = false
        private var stopped = false
        private var loadingDocumentID: UUID?
        private var readyDocumentID: UUID?
        private var lastCommandID: UUID?
        private var lastImageInsertionID: UUID?
        private var requestedInitialFocus = false
        private var editorState: TiptapEditorState?
        private let tableControls = TiptapTableControls()

        init(
            configuration: TiptapConfiguration,
            document: RichTextEditor.Document,
            loadImagePreview: RichTextEditor.ImagePreviewLoader?,
            onUpdate: @escaping (Update) -> Void,
        ) {
            self.configuration = configuration
            self.document = document
            self.loadImagePreview = loadImagePreview
            self.onUpdate = onUpdate
        }

        func makeWebView() -> WKWebView {
            let settings = WKWebViewConfiguration()
            settings.websiteDataStore = .nonPersistent()
            settings.userContentController.add(self, name: "editorState")
            settings.userContentController.add(self, name: "editorTableControls")
            settings.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "editorImage")
            #if os(iOS)
            let webView = EditorWebView(frame: .zero, configuration: settings)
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
            loadImagePreview = view.loadImagePreview
            document = view.document
            animatesDocumentReplacement = view.animatesDocumentReplacement
            let themeChanged = configuration != view.configuration
            configuration = view.configuration
            guard configured, !stopped else { return }

            if themeChanged {
                if !configuration.isEditable {
                    tableControls.remove()
                }
                configure(webView)
            }
            loadDocument(webView)
            if view.focusesEmptyDocument, configuration.isEditable, document.id == readyDocumentID,
               !requestedInitialFocus {
                requestedInitialFocus = true
                focusEmptyDocument(in: webView)
            }
            insertImage(view.imageInsertion, in: webView)
            guard let command = view.command, command.documentID == readyDocumentID,
                  command.documentID == document.id, command.id != lastCommandID
            else { return }
            lastCommandID = command.id
            var arguments: [String: Any] = [
                "documentID": command.documentID.uuidString,
                "blockStyle": NSNull(),
            ]
            switch command.command {
            case let .button(button):
                arguments["command"] = button.rawValue
            case let .blockStyle(style):
                arguments["command"] = "setBlockStyle"
                arguments["blockStyle"] = style.rawValue
            case .openFormatPanel:
                arguments["command"] = "openFormatPanel"
            case .closeFormatPanel:
                arguments["command"] = "closeFormatPanel"
                #if os(iOS)
                webView.becomeFirstResponder()
                #endif
            }
            webView.callAsyncJavaScript(
                "return window.editorBridge.execute(command, documentID, blockStyle)",
                arguments: arguments,
                in: nil, in: .page,
            ) { [weak self] result in
                guard let self, !stopped, command.documentID == document.id, command.id == lastCommandID else { return }
                if (try? result.get()) as? Bool != true {
                    onUpdate(.commandFailed)
                }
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

                let html = (try? result.get()) as? String
                if let html {
                    onUpdate(.event(.changed(documentID: request.documentID, html: html)))
                }
                onUpdate(.event(.imageInsertionFinished(requestID: request.id, inserted: html != nil)))
            }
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
                  webView.url == TiptapAssets.indexURL,
                  let data = try? JSONSerialization.data(withJSONObject: message.body)
            else { return }

            if message.name == "editorTableControls" {
                receiveTableControls(data, in: webView)
                return
            }
            guard var state = try? JSONDecoder().decode(TiptapEditorState.self, from: data),
                  state.documentID == document.id, state.documentID == loadingDocumentID
            else { return }

            let html = state.html
            state.html = nil
            editorState = state
            if readyDocumentID != state.documentID {
                readyDocumentID = state.documentID
                onUpdate(.event(.ready(documentID: state.documentID)))
            }
            onUpdate(.presentation(state))
            if let html {
                onUpdate(.event(.changed(documentID: state.documentID, html: html)))
            }
        }

        private func receiveTableControls(_ data: Data, in webView: WKWebView) {
            guard configuration.isEditable,
                  let state = try? JSONDecoder().decode(TiptapTableControlState.self, from: data),
                  state.documentID == document.id, state.documentID == loadingDocumentID
            else { return }
            tableControls.update(state, in: webView) { [weak self, weak webView] axis, action, requestID in
                guard let self, let webView, !stopped, configuration.isEditable,
                      state.documentID == document.id, state.documentID == readyDocumentID
                else { return }
                webView.callAsyncJavaScript(
                    "return window.editorBridge.executeTableAction(documentID, requestID, axis, action)",
                    arguments: [
                        "documentID": state.documentID.uuidString, "requestID": requestID,
                        "axis": axis.rawValue, "action": action.rawValue,
                    ],
                    in: nil, in: .page, completionHandler: nil,
                )
            }
        }

        func userContentController(
            _: WKUserContentController,
            didReceive message: WKScriptMessage,
            replyHandler: @escaping @MainActor (Any?, String?) -> Void,
        ) {
            guard !stopped, message.name == "editorImage", message.frameInfo.isMainFrame,
                  message.webView?.url == TiptapAssets.indexURL,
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
            controller.removeScriptMessageHandler(forName: "editorTableControls")
            controller.removeScriptMessageHandler(forName: "editorImage", contentWorld: .page)
        }
    }
}

#if os(iOS)
private final class EditorWebView: WKWebView {
    private let emptyAccessoryView = UIView(frame: .zero)

    /// Viku's formatting toolbar already provides a keyboard dismissal action.
    override var inputAccessoryView: UIView? {
        emptyAccessoryView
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

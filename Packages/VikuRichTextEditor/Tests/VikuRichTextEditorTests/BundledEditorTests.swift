import SwiftUI
import Testing
import VikuDesignSystem
@testable import VikuRichTextEditor
import WebKit

@MainActor
struct BundledEditorTests {
    @Test
    func `bundled editor preserves Vikunja metadata and assigns unique checklist IDs`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let configuration = Self.configuration
        _ = try await host.run(
            "window.editorBridge.configure(configuration); return 'ready'",
            arguments: configuration.arguments,
        )
        let html = """
        <p>Edit here</p>
        <ul data-type="taskList"><li data-type="taskItem" data-task-id="original" data-checked="true">
        <p>Milk</p></li></ul>
        <blockquote data-comment-id="123"><p>Quote</p></blockquote>
        <table><tbody><tr><td data-background-color="#e03131"><p>Cell</p></td></tr></tbody></table>
        <p>Two  spaces <mention-user data-id="alice" data-label="Alice"></mention-user></p>
        <p><a href="obsidian://vault/page">Notes</a></p>
        """
        let result = try await host.run("""
        window.editorBridge.loadDocument(html, 'metadata');
        const editor = window.editorBridge.editor;
        editor.commands.insertContentAt(1, 'Edited ');
        let position;
        editor.state.doc.descendants((node, pos) => {
            if (node.type.name === 'taskItem' && node.attrs.taskId === 'original') position = pos + 4;
        });
        editor.commands.setTextSelection(position);
        editor.commands.splitListItem('taskItem');
        const exported = editor.getHTML();
        window.editorBridge.loadDocument(exported, 'metadata-reread');
        const output = new DOMParser().parseFromString(editor.getHTML(), 'text/html');
        const ids = [...output.querySelectorAll('li[data-type="taskItem"]')].map(el => el.dataset.taskId);
        const checks = [
            ids.length === 2 && ids[0] === 'original' && ids[1] && new Set(ids).size === 2,
            output.querySelector('blockquote').dataset.commentId === '123',
            output.querySelector('td').style.backgroundColor === 'rgb(224, 49, 49)',
            output.querySelector('mention-user').dataset.id === 'alice',
            output.querySelector('mention-user').textContent === '@Alice',
            output.body.textContent.includes('Two  spaces'),
            output.querySelector('a').getAttribute('href') === 'obsidian://vault/page',
        ];
        return checks.every(Boolean) ? 'preserved' : JSON.stringify({checks, html: editor.getHTML()});
        """, arguments: ["html": html])
        #expect(result == "preserved")
    }

    @Test
    func `bundled editor preserves existing extended formatting after editing another paragraph`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let configuration = Self.configuration
        _ = try await host.run(
            "window.editorBridge.configure(configuration); return 'ready'",
            arguments: configuration.arguments,
        )
        let html = """
        <h2>Edit this heading</h2><p>x<sup>2</sup> and H<sub>2</sub>O</p>
        <p><mark data-color="#00ff00" style="background-color:#00ff00">Highlight</mark>
        <span style="color:#e03131">Colored</span></p>
        """
        let preserved = try await host.run("""
        window.editorBridge.loadDocument(html, 'preservation');
        const editor = window.editorBridge.editor;
        editor.commands.insertContentAt(1, 'Edited ');
        const exported = editor.getHTML();
        window.editorBridge.loadDocument(exported, 'reread');
        const output = new DOMParser().parseFromString(editor.getHTML(), 'text/html');
        return [
            output.querySelector('h2').textContent.startsWith('Edited '),
            output.querySelector('sup').textContent === '2',
            output.querySelector('sub').textContent === '2',
            output.querySelector('mark').style.backgroundColor === 'rgb(0, 255, 0)',
            output.querySelector('span').style.color === 'rgb(224, 49, 49)',
            document.querySelector('[data-command="highlight"]') === null,
        ].every(Boolean) ? 'preserved' : 'lost';
        """, arguments: ["html": html])
        #expect(preserved == "preserved")
    }

    @Test
    func `list items have less vertical space between them than standalone paragraphs`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let html = """
        <p>First paragraph</p><p>Second paragraph</p>
        <ul><li><p>First bullet</p></li><li><p>Second bullet</p></li></ul>
        <ol><li><p>First step</p></li><li><p>Second step</p></li></ol>
        """
        var arguments = Self.configuration.arguments
        arguments["html"] = html
        let result = try await host.run("""
        window.editorBridge.configure(configuration);
        window.editorBridge.loadDocument(html, 'list-spacing');
        const editor = window.editorBridge.editor.view.dom;
        function verticalGap(selector) {
            const [first, second] = editor.querySelectorAll(selector);
            return second.getBoundingClientRect().top - first.getBoundingClientRect().bottom;
        }
        const paragraphGap = verticalGap(':scope > p');
        const listGaps = [verticalGap('ul > li > p'), verticalGap('ol > li > p')];
        return listGaps.every(gap => gap > 0 && gap < paragraphGap)
            ? 'compact'
            : JSON.stringify({paragraphGap, listGaps});
        """, arguments: arguments)
        #expect(result == "compact")
    }

    @Test
    func `checklist boxes align with the first text line including wrapped and nested items`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let html = """
        <ul data-type="taskList">
          <li data-type="taskItem" data-checked="true" data-task-id="parent">
            <label><input type="checkbox" checked><span></span></label>
            <div><p>This checklist item wraps onto another line in a narrow editor.</p>
              <ul data-type="taskList">
                <li data-type="taskItem" data-checked="false" data-task-id="child"><p>Nested checklist item</p></li>
              </ul>
            </div>
          </li>
        </ul>
        """
        var arguments = Self.configuration.arguments
        arguments["html"] = html
        let result = try await host.run("""
        window.editorBridge.configure(configuration);
        window.editorBridge.loadDocument(html, 'checklist-layout');
        const editor = window.editorBridge.editor.view.dom;
        editor.style.width = '220px';
        const items = [...editor.querySelectorAll('ul[data-type="taskList"] > li')];
        const layouts = items.map(item => {
            const checkbox = item.querySelector(':scope > label > input').getBoundingClientRect();
            const range = document.createRange();
            range.selectNodeContents(item.querySelector(':scope > div > p'));
            const lines = range.getClientRects();
            const firstLine = lines[0];
            const center = (checkbox.top + checkbox.bottom) / 2;
            return {
                aligned: checkbox.right <= firstLine.left && center >= firstLine.top && center <= firstLine.bottom,
                lines: lines.length,
            };
        });
        return layouts.length === 2 && layouts[0].lines > 1 && layouts.every(layout => layout.aligned)
            ? 'aligned'
            : JSON.stringify(layouts);
        """, arguments: arguments)
        #expect(result == "aligned")
    }

    @Test
    func `native bridge emits readiness, edits and failure for the current document`() async throws {
        let first = RichTextEditor.Document(html: "<p>First</p>")
        let skipped = RichTextEditor.Document(html: "<p>Skipped</p>")
        let next = RichTextEditor.Document(html: "<b>Two</b>  spaces")
        let events = EditorEvents()

        let coordinator = Self.editor(first, events: events).makeCoordinator()
        let webView = coordinator.makeWebView()
        defer { coordinator.detach(webView) }
        let host = WebViewTestHost(webView: webView)

        try await events.wait(for: .ready(documentID: first.id))
        coordinator.update(webView, with: Self.editor(skipped, events: events))
        coordinator.update(webView, with: Self.editor(next, events: events))
        try await events.wait(for: .ready(documentID: next.id))
        #expect(events.values == [.ready(documentID: first.id), .ready(documentID: next.id)])

        let html = try await host.run("""
        const editor = window.editorBridge.editor;
        editor.commands.insertContentAt(1, 'Edited ');
        return editor.getHTML();
        """)
        try await events.wait(for: .changed(documentID: next.id, html: html))
        #expect(html.contains("Edited"))
        #expect(html.contains("<strong>"))
        #expect(html.contains("  spaces"))

        coordinator.webViewWebContentProcessDidTerminate(webView)
        #expect(events.values.last == .failed(documentID: next.id))
    }

    @Test
    func `attachment previews retry after an offline edit without changing the stored HTML`() async throws {
        let source = "/api/v1/tasks/25/attachments/7"
        let original = RichTextEditor.Document(html: """
        <p>Edit here</p><img src="#" data-src="\(source)" alt="Fixture attachment">
        """)
        let png = """
        iVBORw0KGgoAAAANSUhEUgAAAEAAAAAoCAIAAADBrGu+AAAAWUlEQVR4nO3PUQkAIBTAwJfJpgawqyH8OITBAtxm
        7fN1wwUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWPHYBFn3AxMq4
        L64AAAAASUVORK5CYII=
        """
        let imageData = try #require(Data(base64Encoded: png, options: .ignoreUnknownCharacters))
        let loader = PreviewLoader(source: source, data: imageData)
        let events = EditorEvents()
        let coordinator = Self.editor(original, events: events) { source in
            try await loader.load(source)
        }.makeCoordinator()
        let webView = coordinator.makeWebView()
        defer { coordinator.detach(webView) }
        let host = WebViewTestHost(webView: webView)

        try await events.wait(for: .ready(documentID: original.id))
        let fallback = try await host.run("""
        const retry = document.querySelector('.editor-image button');
        for (let attempt = 0; retry.hidden && attempt < 100; attempt++) {
            await new Promise(resolve => setTimeout(resolve, 10));
        }
        return !retry.hidden && retry.previousElementSibling.textContent ? 'shown' : 'missing';
        """)
        #expect(fallback == "shown")
        #expect(events.values == [.ready(documentID: original.id)])

        let editedHTML = try await host.run("""
        const editor = window.editorBridge.editor;
        editor.commands.insertContentAt(1, 'Offline edit ');
        return editor.getHTML();
        """)
        try await events.wait(for: .changed(documentID: original.id, html: editedHTML))
        #expect(editedHTML.contains("data-src=\"\(source)\""))
        #expect(editedHTML.contains("src=\"#\""))

        await loader.reconnect()
        let result = try await host.run("""
        const retry = document.querySelector('.editor-image button');
        retry.click();
        const image = document.querySelector('.editor-image img');
        for (let attempt = 0; image.hidden && attempt < 100; attempt++) {
            await new Promise(resolve => setTimeout(resolve, 10));
        }
        const correctPreview = !image.hidden && image.naturalWidth === 64 && image.alt === 'Fixture attachment';
        return correctPreview && window.editorBridge.editor.getHTML() === savedHTML ? 'rendered' : 'failed';
        """, arguments: ["savedHTML": editedHTML])
        #expect(result == "rendered")
        #expect(events.values == [.ready(documentID: original.id), .changed(documentID: original.id, html: editedHTML)])
    }

    @Test
    func `native image insertion publishes draft HTML before acknowledging completion`() async throws {
        let document = RichTextEditor.Document(html: "")
        let events = EditorEvents()
        var editor = Self.editor(document, events: events)
        let coordinator = editor.makeCoordinator()
        let webView = coordinator.makeWebView()
        defer { coordinator.detach(webView) }
        try await events.wait(for: .ready(documentID: document.id))

        let source = "https://example.test/api/v1/tasks/7/attachments/100"
        let request = RichTextEditor.ImageInsertion(documentID: document.id, source: source)
        editor.imageInsertion = request
        coordinator.update(webView, with: editor)
        coordinator.update(webView, with: editor)
        let finished = RichTextEditor.Event.imageInsertionFinished(requestID: request.id, inserted: true)
        try await events.wait(for: finished)

        #expect(events.values.count == 3)
        guard case let .changed(documentID, html) = events.values.dropFirst().first else {
            Issue.record("Expected the draft change before the insertion acknowledgement")
            return
        }
        #expect(documentID == document.id)
        #expect(html.components(separatedBy: "<img").count == 2)
        #expect(html.contains("data-src=\"\(source)\""))
        #expect(events.values.last == finished)
    }

    @Test
    func `format panel highlights retained text without changing document markup`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let result = try await host.run("""
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        const original = '<p>First <em>second</em>.</p>';
        bridge.loadDocument(original, 'format-selection');
        const editor = bridge.editor;
        editor.commands.setTextSelection({ from: 3, to: 11 });
        bridge.execute('openFormatPanel', 'format-selection');
        const selectedText = () => [...editor.view.dom.querySelectorAll('.format-selection')]
            .map(node => node.textContent).join('');
        const initialText = selectedText();
        const initialHTML = editor.getHTML();
        const highlight = editor.view.dom.querySelector('.format-selection');
        const painted = highlight && getComputedStyle(highlight).backgroundColor !== 'rgba(0, 0, 0, 0)';

        bridge.execute('strike', 'format-selection');
        const updatedText = selectedText();
        const updatedHTML = editor.getHTML();
        bridge.execute('closeFormatPanel', 'format-selection');
        const clearedOnClose = selectedText() === '';
        bridge.execute('openFormatPanel', 'format-selection');
        bridge.loadDocument('<p>Replacement</p>', 'replacement');
        const clearedOnReplacement = selectedText() === '';

        const checks = [
            initialText === 'rst seco' && initialHTML === original && painted,
            updatedText === initialText && updatedHTML.includes('<s>') && !updatedHTML.includes('format-selection'),
            clearedOnClose,
            clearedOnReplacement,
        ];
        const details = {checks, initialText, initialHTML, updatedText, updatedHTML};
        return checks.every(Boolean) ? 'verified' : JSON.stringify(details);
        """, arguments: Self.configuration.arguments)
        #expect(result == "verified")
    }

    private static var configuration: TiptapConfiguration {
        TiptapConfiguration(palette: .standard, environment: EnvironmentValues(), bodySize: 17, headingSize: 22)
    }

    private static func editor(
        _ document: RichTextEditor.Document,
        events: EditorEvents,
        loadImagePreview: RichTextEditor.ImagePreviewLoader? = nil,
    ) -> TiptapWebView {
        TiptapWebView(
            configuration: configuration, command: nil, document: document, loadImagePreview: loadImagePreview,
        ) { update in
            if case let .event(event) = update {
                events.values.append(event)
            }
        }
    }
}

@MainActor
private final class WebViewTestHost: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private var loading: CheckedContinuation<Void, any Error>?
    private var timeout: Task<Void, Never>?

    init(webView: WKWebView? = nil) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        self.webView = webView ?? WKWebView(frame: .zero, configuration: configuration)
        super.init()
        if webView == nil {
            self.webView.navigationDelegate = self
        }
    }

    func load(_ url: URL) async throws {
        try await withCheckedThrowingContinuation { continuation in
            loading = continuation
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                self?.finish(.failure(URLError(.timedOut)))
            }
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }

    func run(_ script: String, arguments: [String: Any] = [:]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
                switch result {
                case let .success(value):
                    if let string = value as? String {
                        continuation.resume(returning: string)
                    } else {
                        continuation.resume(throwing: URLError(.cannotParseResponse))
                    }
                case let .failure(error): continuation.resume(throwing: error)
                }
            }
        }
    }

    private func finish(_ result: Result<Void, any Error>) {
        timeout?.cancel()
        let continuation = loading
        loading = nil
        continuation?.resume(with: result)
    }

    func webView(_: WKWebView, didFinish _: WKNavigation?) {
        finish(.success(()))
    }

    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation?, withError error: any Error) {
        finish(.failure(error))
    }

    func webView(_: WKWebView, didFail _: WKNavigation?, withError error: any Error) {
        finish(.failure(error))
    }

    func webViewWebContentProcessDidTerminate(_: WKWebView) {
        finish(.failure(URLError(.cannotLoadFromNetwork)))
    }
}

@MainActor
private final class EditorEvents {
    var values: [RichTextEditor.Event] = []

    func wait(for event: RichTextEditor.Event) async throws {
        let deadline = ContinuousClock.now + .seconds(15)
        while !values.contains(event) {
            if ContinuousClock.now >= deadline {
                throw URLError(.timedOut)
            }
            if case .failed = values.last {
                throw URLError(.cannotParseResponse)
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

private actor PreviewLoader {
    let source: String
    let data: Data
    private var offline = true

    init(source: String, data: Data) {
        self.source = source
        self.data = data
    }

    func load(_ requestedSource: String) throws -> Data {
        guard requestedSource == source else { throw URLError(.badURL) }
        guard !offline else { throw URLError(.notConnectedToInternet) }
        return data
    }

    func reconnect() {
        offline = false
    }
}

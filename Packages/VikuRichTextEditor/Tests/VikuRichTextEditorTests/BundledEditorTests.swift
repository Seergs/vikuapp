import SwiftUI
import Testing
import VikuDesignSystem
import VikunjaCore
@testable import VikuRichTextEditor
import WebKit
#if os(iOS)
import UIKit
#endif

/// `.serialized`: every web view runs its own web content process. Loading them all at once
/// starves a CI runner, and WebKit then delivers resize and focus events seconds late.
@MainActor
@Suite(.serialized)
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
    func `inline formatting uses the editor styles and preserves authored colors`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let result = try await host.run("""
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        bridge.loadDocument(
            '<p><mark>Default</mark> <mark data-color="#00ff00">Custom</mark> ' +
            '<code>Inline</code> <a href="https://example.test/">Link</a></p><pre><code>Block</code></pre>',
            'inline-styles'
        );
        const editor = bridge.editor;
        const root = editor.view.dom;
        const [defaultHighlight, customHighlight] = root.querySelectorAll('mark');
        const inlineCode = getComputedStyle(root.querySelector('p > code'));
        const paragraph = getComputedStyle(root.querySelector('p'));
        const block = getComputedStyle(root.querySelector('pre'));
        const blockCode = getComputedStyle(root.querySelector('pre > code'));
        const link = root.querySelector('a');
        const checks = {
            paleOrange: getComputedStyle(defaultHighlight).backgroundColor === 'rgb(255, 218, 184)',
            customColor: getComputedStyle(customHighlight).backgroundColor === 'rgb(0, 255, 0)',
            smallerInlineCode: parseFloat(inlineCode.fontSize) < parseFloat(paragraph.fontSize),
            blockCodeInheritsSize: blockCode.fontSize === block.fontSize,
            linkStyle: getComputedStyle(link).textDecorationLine === 'underline' &&
                getComputedStyle(link).fontWeight === '500' &&
                link.getAttribute('href') === 'https://example.test/',
            defaultColorIsPresentationOnly: editor.getHTML().includes('<mark>Default</mark>'),
        };
        return Object.values(checks).every(Boolean) ? 'verified' : JSON.stringify(checks);
        """, arguments: Self.configuration.arguments)
        #expect(result == "verified")
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func `links are underlined and legible in the standard palette`(scheme: ColorScheme) async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let configuration = TiptapConfiguration(
            palette: .standard, environment: environment, bodySize: 17, headingSize: 22,
        )
        let result = try await host.run("""
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        bridge.loadDocument(
            '<p>Paragraph <a href="https://example.test/">Link</a></p>' +
            '<h2>Heading <a href="https://example.test/">Link</a></h2>' +
            '<p><strong>Bold <a href="https://example.test/">Link</a></strong></p>',
            'link-contrast'
        );
        const context = document.createElement('canvas').getContext('2d', { willReadFrequently: true });
        function luminance(color) {
            context.fillStyle = color;
            context.fillRect(0, 0, 1, 1);
            const [r, g, b] = Array.from(context.getImageData(0, 0, 1, 1).data, value => {
                const channel = value / 255;
                return channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4;
            });
            return 0.2126 * r + 0.7152 * g + 0.0722 * b;
        }
        const links = Array.from(bridge.editor.view.dom.querySelectorAll('a'));
        const background = luminance(getComputedStyle(document.documentElement).backgroundColor);
        const readable = links.length === 3 && links.every(link => {
            const style = getComputedStyle(link);
            const foreground = luminance(style.color);
            const contrast = (Math.max(background, foreground) + 0.05) / (Math.min(background, foreground) + 0.05);
            return style.textDecorationLine === 'underline' && contrast >= 4.5;
        });
        return readable ? 'verified' : 'insufficient contrast or missing underline';
        """, arguments: configuration.arguments)
        #expect(result == "verified")
    }

    @Test
    func `top-level lists sit flush with the content and keep compact spacing`() async throws {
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
        editor.style.width = '320px';
        function verticalGap(selector) {
            const [first, second] = editor.querySelectorAll(selector);
            return second.getBoundingClientRect().top - first.getBoundingClientRect().bottom;
        }
        const paragraphGap = verticalGap(':scope > p');
        const listGaps = [verticalGap('ul > li'), verticalGap('ol > li')];
        const lists = [...editor.querySelectorAll(':scope > :is(ul, ol)')];
        const flush = lists.every(list => getComputedStyle(list).paddingInlineStart === '0px' &&
            getComputedStyle(list).listStylePosition === 'inside');
        const number = getComputedStyle(editor.querySelector('ol > li'), '::marker');
        const numberedMarker = number.fontWeight === '500' && number.color !== getComputedStyle(editor).color;
        const singleLine = [...editor.querySelectorAll('li')].every(item =>
            item.getBoundingClientRect().height < 1.5 * parseFloat(getComputedStyle(item).lineHeight));
        return flush && numberedMarker && singleLine && listGaps.every(gap => gap > 0 && gap < paragraphGap)
            ? 'compact'
            : JSON.stringify({paragraphGap, listGaps, flush, numberedMarker, singleLine});
        """, arguments: arguments)
        #expect(result == "compact")
    }

    @Test(arguments: ["numberedShortcut", "bulletShortcut", "bulletToolbar"])
    func `an empty list item places the caret where the text will start`(insertion: String) async throws {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        let host = WebViewTestHost(webView: webView)
        try await host.load(#require(TiptapAssets.indexURL))
        var arguments = Self.configuration.arguments
        arguments["insertion"] = insertion
        let result = try await host.run("""
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        const shortcut = { numberedShortcut: '1.', bulletShortcut: '-' }[insertion] ?? '';
        const documentID = 'empty-list';
        bridge.loadDocument('<p>' + shortcut + '</p>', documentID);
        const editor = bridge.editor;
        const view = editor.view;
        view.focus();
        const inputPosition = shortcut.length + 1;
        editor.commands.setTextSelection(inputPosition);
        const handled = shortcut
            ? view.someProp('handleTextInput', handler => handler(view, inputPosition, inputPosition, ' '))
            : bridge.execute('bulletList', documentID);
        const listTag = insertion === 'numberedShortcut' ? 'ol' : 'ul';
        const item = view.dom.querySelector(listTag + ' > li');
        if (!handled || !item) return 'no list item';
        const paragraph = item.firstElementChild;
        const position = view.state.selection.head;
        const emptyCaret = view.coordsAtPos(position);
        const emptyBox = paragraph.getBoundingClientRect();
        const hasEditableBox = getComputedStyle(paragraph).display === 'inline-block';
        editor.commands.insertContent('First step');
        const textStart = view.coordsAtPos(position);
        const checks = {
            hasEditableBox,
            afterMarker: emptyBox.left > item.getBoundingClientRect().left + 4 &&
                Math.abs(emptyCaret.left - emptyBox.left) < 1,
            typingStartsAtCaret: Math.abs(emptyCaret.left - textStart.left) < 1,
            singleLine: Math.abs(emptyCaret.top - textStart.top) < 3,
            typedInsideItem: paragraph.textContent === 'First step',
        };
        return Object.values(checks).every(Boolean) ? 'verified' : JSON.stringify({checks, emptyCaret, textStart});
        """, arguments: arguments)
        #expect(result == "verified")
    }

    @Test(arguments: [(edge: 1, expected: "x docs"), (edge: 5, expected: "docs x")])
    func `text typed through WebKit at a link edge stays outside the link`(edge: Int, expected: String) async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        var arguments = Self.configuration.arguments
        arguments["edge"] = edge
        arguments["typed"] = edge == 1 ? ["x", " "] : [" ", "x"]
        let result = try await host.run("""
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        bridge.loadDocument('<p><a href="https://example.test">docs</a></p>', 'link-edge');
        const editor = bridge.editor;
        editor.view.focus();
        editor.commands.setTextSelection(edge);
        for (const character of typed) {
            document.execCommand('insertText', false, character);
            // ProseMirror reads DOM changes from a mutation observer.
            await new Promise(resolve => setTimeout(resolve, 50));
        }
        const output = new DOMParser().parseFromString(editor.getHTML(), 'text/html').body;
        const links = [...output.querySelectorAll('a')].map(link => link.textContent);
        return JSON.stringify([links, output.textContent.replaceAll('\\u00a0', ' ')]);
        """, arguments: arguments)
        #expect(result == #"[["docs"],"\#(expected)"]"#)
    }

    @Test
    func `bundled editor inserts images after code blocks and resumes the caret after a picker`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let configuration = Self.configuration
        let result = try await host.run("""
        window.editorBridge.configure(configuration);
        const bridge = window.editorBridge;
        const editor = bridge.editor;
        bridge.loadDocument('<pre><code>line one\\nline two</code></pre><p>after</p>', 'image');
        editor.view.focus();
        editor.commands.setTextSelection(5);
        window.editorBridge.configure({ ...configuration, isEditable: false });
        const blurred = document.activeElement !== editor.view.dom;
        window.editorBridge.configure(configuration);
        const resumed = bridge.resumeEditing('image') && document.activeElement === editor.view.dom;
        const inserted = bridge.insertImage('image', 'https://example.test/api/v1/tasks/1/attachments/2');
        const output = new DOMParser().parseFromString(inserted.html, 'text/html').body;
        const checks = [
            blurred, resumed,
            [...output.children].map(element => element.tagName).join() === 'PRE,IMG,P',
            output.querySelector('pre').textContent === 'line one\\nline two',
            editor.state.selection.$head.parent.textContent === 'after',
        ];
        return checks.every(Boolean) ? 'verified' : JSON.stringify({ checks, html: inserted.html });
        """, arguments: configuration.arguments)
        #expect(result == "verified")
    }

    @Test
    func `dark code blocks scroll long lines and preserve explicit line breaks`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let result = try await host.run(Self.codeBlockLayoutScript, arguments: Self.configuration.arguments)
        #expect(result == "verified")
    }

    @Test
    func `every offered code language is bundled and colors code with the native palette`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        var arguments = Self.configuration.arguments
        arguments["languages"] = TiptapCodeLanguage.allCases.map(\.rawValue)
        let result = try await host.run(#"""
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        bridge.loadDocument('<pre><code>let a = "b"</code></pre><p></p>', 'languages');
        const editor = bridge.editor;
        editor.commands.setTextSelection(2);
        const rejected = languages.filter(language => !bridge.execute('setCodeLanguage', 'languages', language));
        bridge.execute('setCodeLanguage', 'languages', 'swift');
        const root = editor.view.dom;
        const plain = getComputedStyle(root.querySelector('pre code')).color;
        const keyword = getComputedStyle(root.querySelector('.code-token-keyword')).color;
        const string = getComputedStyle(root.querySelector('.code-token-string')).color;
        const checks = {
            rejected: rejected.length === 0,
            distinctColors: new Set([plain, keyword, string]).size === 3,
            label: root.querySelector('.code-block-language').textContent === 'Swift',
            saved: editor.getHTML() === '<pre><code class="language-swift">let a = "b"</code></pre><p></p>',
        };
        return Object.values(checks).every(Boolean)
            ? 'verified' : JSON.stringify({ checks, rejected, html: editor.getHTML() });
        """#, arguments: arguments)
        #expect(result == "verified")
    }

    @Test
    func `a code block takes over the toolbar except while the format panel is open`() throws {
        func state(formatPanelOpen: Bool, codeBlock: String) throws -> TiptapEditorState {
            let json = """
            {"focused": true, "toolbarActive": true, "isEmpty": false, "formatPanelOpen": \(formatPanelOpen),
             "hasTextSelection": true, "canLink": false, "editingLink": false, "inTable": true, "hasHeaderRow": false,
             "active": [], "availableCommands": [], "availableBlockStyles": [], "blockStyle": null,
             "documentID": "\(UUID().uuidString)", "codeBlock": \(codeBlock)}
            """
            return try JSONDecoder().decode(TiptapEditorState.self, from: Data(json.utf8))
        }
        let swift = try state(formatPanelOpen: false, codeBlock: #"{"language": "swift"}"#)
        #expect(swift.toolbarMode == .codeBlock)
        #expect(swift.codeBlock?.language == "swift")
        #expect(try state(formatPanelOpen: false, codeBlock: #"{"language": null}"#).toolbarMode == .codeBlock)
        #expect(try state(formatPanelOpen: true, codeBlock: #"{"language": null}"#).toolbarMode == .format)
        #expect(try state(formatPanelOpen: false, codeBlock: "null").toolbarMode == .text)
    }

    @Test
    func `lists show their own toolbar until text is selected or another mode applies`() throws {
        func mode(
            _ active: String, selection: Bool = false, table: Bool = false, panel: Bool = false,
        ) throws -> TiptapEditorState.ToolbarMode {
            let json = """
            {"focused": true, "toolbarActive": true, "isEmpty": false, "formatPanelOpen": \(panel),
             "hasTextSelection": \(selection), "canLink": true, "editingLink": false, "inTable": \(table),
             "hasHeaderRow": false, "active": [\(active)], "availableCommands": [], "availableBlockStyles": [],
             "blockStyle": 0, "documentID": "\(UUID().uuidString)", "codeBlock": null}
            """
            return try JSONDecoder().decode(TiptapEditorState.self, from: Data(json.utf8)).toolbarMode
        }
        for list in [#""bulletList""#, #""orderedList""#, #""taskList""#] {
            #expect(try mode(list) == .list)
        }
        #expect(try mode("") == .base)
        #expect(try mode(#""bulletList""#, selection: true) == .text)
        #expect(try mode(#""bulletList""#, table: true) == .table)
        #expect(try mode(#""bulletList""#, panel: true) == .format)
    }

    @Test
    func `a checklist nested in another list is indented and an outer one is not`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let result = try await host.run(#"""
        window.editorBridge.configure(configuration);
        const editor = window.editorBridge.editor;
        const checklist = '<ul data-type="taskList"><li data-type="taskItem"><p>Task</p></li></ul>';
        window.editorBridge.loadDocument(`<ol><li><p>One</p>${checklist}</li></ol>${checklist}`, 'indentation');
        const root = editor.view.dom;
        const left = selector => root.querySelector(selector).getBoundingClientRect().left;
        const margin = left('ol');
        return left('ol input') > margin && left(':scope > ul input') === margin
            ? 'verified' : JSON.stringify([margin, left('ol input'), left(':scope > ul input')]);
        """#, arguments: Self.configuration.arguments)
        #expect(result == "verified")
    }

    @Test
    func `list actions are available in paragraphs and unavailable in headings`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        for (html, expected) in [("<p>Text</p>", true), ("<h2>Title</h2>", false), ("<ul><li>Item</li></ul>", true)] {
            let json = try await host.run("""
            const messages = [];
            window.webkit = { messageHandlers: { editorState: { postMessage: state => messages.push(state) } } };
            const bridge = window.editorBridge;
            bridge.configure(configuration);
            bridge.loadDocument(html, documentID);
            bridge.editor.commands.setTextSelection(html.startsWith('<ul>') ? 3 : 1);
            return JSON.stringify(messages.at(-1));
            """, arguments: Self.configuration.arguments.merging(
                ["html": html, "documentID": UUID().uuidString],
            ) { $1 })
            let state = try JSONDecoder().decode(TiptapEditorState.self, from: Data(json.utf8))
            #expect(state.canUseLists == expected, "\(html)")
        }
    }

    @Test(arguments: [false, true], [false, true])
    func `a viewport or floating toolbar change reveals a covered caret once per focus`(
        usesFloatingToolbar: Bool,
        reversesNativeScroll: Bool,
    ) async throws {
        let webConfiguration = WKWebViewConfiguration()
        webConfiguration.websiteDataStore = .nonPersistent()
        webConfiguration.preferences.inactiveSchedulingPolicy = .none
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 700), configuration: webConfiguration)
        let host = WebViewTestHost(webView: webView)
        try await host.load(#require(TiptapAssets.indexURL))
        var setupArguments = Self.configuration.arguments
        setupArguments["reversesNativeScroll"] = reversesNativeScroll
        let initial = try await host.run(Self.focusRevealSetupScript, arguments: setupArguments)
        try #require(initial == "ready")

        if reversesNativeScroll {
            _ = try await host.run("window.scrollTo(0, 0); return 'scrolled';")
        }
        let toolbarHeight = usesFloatingToolbar ? 375 : 0
        if usesFloatingToolbar {
            _ = try await host.run("""
            window.editorBridge.setBottomOcclusion(toolbarHeight);
            return String(visualViewport.height);
            """, arguments: ["toolbarHeight": toolbarHeight])
        } else {
            webView.frame.size.height = 325
        }
        let measureReveal = """
        const editor = window.editorBridge.editor;
        const {selection} = editor.state;
        const caret = editor.view.coordsAtPos(selection.head);
        const {height, offsetTop} = visualViewport;
        if (height - toolbarHeight !== 325 || caret.bottom > offsetTop + height - toolbarHeight + 1) {
            return 'waiting: ' + JSON.stringify({
                height, offsetTop, toolbarHeight, caretBottom: caret.bottom, scrollY: window.scrollY,
                head: selection.head, focused: editor.view.hasFocus(), scrollRequests: window.editorScrollRequests,
            });
        }
        const behavior = reversesNativeScroll || window.matchMedia('(prefers-reduced-motion: reduce)').matches
            ? 'auto' : 'smooth';
        return window.editorScrollRequests === 1 && window.editorScrollBehavior === behavior && selection.empty &&
            selection.$head.parent.textContent === 'Line 14' && selection.$head.parentOffset === 3 &&
            !editor.can().undo() ? 'verified' : 'unexpected editor state';
        """
        let revealDeadline = ContinuousClock.now + .seconds(3)
        let arguments: [String: Any] = ["toolbarHeight": toolbarHeight, "reversesNativeScroll": reversesNativeScroll]
        var result = try await host.run(measureReveal, arguments: arguments)
        while result.hasPrefix("waiting"), ContinuousClock.now < revealDeadline {
            try await Task.sleep(for: .milliseconds(20))
            result = try await host.run(measureReveal, arguments: arguments)
        }
        #expect(result == "verified")
        webView.frame.size.height -= 75
        let requests = try await host.run("""
        await new Promise(resolve => setTimeout(resolve, 200));
        return String(window.editorScrollRequests);
        """)
        #expect(requests == "1")
    }

    @Test
    func `floating toolbar leaves the viewport intact and keeps the last line reachable`() async throws {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 325))
        let host = WebViewTestHost(webView: webView)
        try await host.load(#require(TiptapAssets.indexURL))
        let result = try await host.run("""
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        const html = Array.from({length: 24}, (_, index) => '<p>Line ' + (index + 1) + '</p>').join('');
        bridge.loadDocument(html, 'long-description');
        const baselineHeight = window.innerHeight;
        const documentHeight = document.scrollingElement.scrollHeight;
        const toolbarHeight = 60;
        bridge.configure({...configuration, bottomOcclusion: 34});
        const editor = bridge.editor;
        const bottomOfCaret = () => editor.view.coordsAtPos(editor.state.selection.head).bottom;
        const toolbarTop = baselineHeight - toolbarHeight;
        editor.view.dom.focus({preventScroll: true});
        editor.commands.setTextSelection(editor.state.doc.content.size - 1);
        window.scrollTo(0, document.scrollingElement.scrollHeight);
        const positionBeforeToolbar = window.scrollY;
        const heightBeforeToolbar = document.scrollingElement.scrollHeight;
        bridge.configure(configuration);
        const didNotClampScroll = document.scrollingElement.scrollHeight === heightBeforeToolbar &&
            window.scrollY === positionBeforeToolbar;
        bridge.configure({...configuration, bottomOcclusion: toolbarHeight});
        window.scrollTo(0, document.scrollingElement.scrollHeight);
        const lastLineReachable = bottomOfCaret() <= toolbarTop;
        const viewportUnchanged = window.innerHeight === baselineHeight;

        // Start a line behind the toolbar, then keep typing. The cursor should scroll into view.
        window.scrollBy(0, -toolbarHeight);
        const lastLineStartsBehindToolbar = bottomOfCaret() > toolbarTop;
        editor.view.dispatch(editor.state.tr.insertText(' edited').scrollIntoView());
        const typingKeepsCaretVisible = bottomOfCaret() <= toolbarTop &&
            editor.state.selection.$head.parent.textContent === 'Line 24 edited';

        editor.view.dom.blur();
        bridge.configure(configuration);
        const removesScrollRoom = document.scrollingElement.scrollHeight === documentHeight;
        const checks = {
            didNotClampScroll, viewportUnchanged, lastLineReachable, lastLineStartsBehindToolbar,
            typingKeepsCaretVisible, removesScrollRoom,
        };
        return Object.values(checks).every(Boolean) ? 'verified' : JSON.stringify(checks);
        """, arguments: Self.configuration.arguments)
        #expect(result == "verified")
    }

    @Test
    func `keyboard assistance follows the caret without changing the document`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let result = try await host.run("""
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        bridge.loadDocument('<p>Before</p><pre><code>let</code></pre><p>After</p>', 'keyboard');
        const editor = bridge.editor;
        const input = editor.view.dom;
        const originalHTML = editor.getHTML();
        const traits = () => ['autocorrect', 'autocapitalize', 'spellcheck', 'writingsuggestions']
            .map(name => input.getAttribute(name));
        const isDefault = () => traits().every(value => value === null);
        const isDisabled = () => traits().join(',') === 'off,off,false,false';
        editor.view.focus();
        const startsInProse = isDefault();
        editor.commands.setTextSelection(10);
        const codeDisablesAssistance = isDisabled();
        const caretStaysInCode = editor.state.selection.head === 10 &&
            input.querySelector('code').contains(window.getSelection().anchorNode);
        editor.commands.setTextSelection(14);
        const proseRestoresAssistance = isDefault();
        const focusSurvives = document.activeElement === input;
        const documentUnchanged = editor.getHTML() === originalHTML && !editor.can().undo();
        bridge.loadDocument('<pre><code>let</code></pre>', 'starts-in-code');
        const codeReadyBeforeFocus = isDisabled() && document.activeElement !== input;
        bridge.loadDocument('<p>Before</p>', 'starts-in-prose');
        const proseReadyBeforeFocus = isDefault();
        const checks = {startsInProse, codeDisablesAssistance, caretStaysInCode, proseRestoresAssistance,
            focusSurvives, documentUnchanged, codeReadyBeforeFocus, proseReadyBeforeFocus};
        return Object.values(checks).every(Boolean) ? 'verified' : JSON.stringify(checks);
        """, arguments: Self.configuration.arguments)
        #expect(result == "verified")
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func `table cells use compact spacing and subtle theme colors`(scheme: ColorScheme) async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let configuration = TiptapConfiguration(
            palette: .standard, environment: environment, bodySize: 17, headingSize: 22,
        )
        let result = try await host.run("""
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        bridge.loadDocument(
            '<table><tr><th>Header</th></tr><tr><td>Cell</td></tr>' +
            '<tr><td data-background-color="#e03131">Colored</td></tr></table>', 'table-style'
        );
        const editor = bridge.editor.view.dom;
        const tableStyle = getComputedStyle(editor.querySelector('table'));
        const cell = editor.querySelector('td');
        const cellStyle = getComputedStyle(cell);
        const headerStyle = getComputedStyle(editor.querySelector('th'));
        const paragraphStyle = getComputedStyle(cell.firstElementChild);
        const columnMarker = getComputedStyle(editor.querySelector('.table-column-marker'));
        const rowMarker = getComputedStyle(editor.querySelector('.table-row-marker'));
        const context = document.createElement('canvas').getContext('2d');
        function sample(color) {
            context.clearRect(0, 0, 1, 1);
            context.fillStyle = color;
            context.fillRect(0, 0, 1, 1);
            const [red, green, blue] = context.getImageData(0, 0, 1, 1).data;
            return { brightness: (red + green + blue) / 3, blueTint: blue - red };
        }
        const body = sample(cellStyle.backgroundColor);
        const header = sample(headerStyle.backgroundColor);
        const border = sample(tableStyle.backgroundColor);
        const gridBorder = parseFloat(tableStyle.borderTopWidth);
        const markerBackground = sample(columnMarker.backgroundColor).brightness;
        const markerIcon = sample(columnMarker.color).brightness;
        const secondary = sample(configuration.theme.secondary).brightness;
        const coloredCell = editor.querySelector('td[data-background-color]');
        const checks = {
            bodyUsesCard: cellStyle.backgroundColor !== headerStyle.backgroundColor &&
                body.brightness === sample(configuration.theme.card).brightness,
            headerBlueGray: header.blueTint > body.blueTint && Math.abs(header.brightness - body.brightness) < 20,
            borderSubtle: Math.abs(border.brightness - body.brightness) <
                Math.abs(sample(configuration.theme.text).brightness - body.brightness) * 0.16,
            headerTypography: headerStyle.textAlign === 'left' && headerStyle.fontWeight === '500',
            verticallyCentered: cellStyle.verticalAlign === 'middle' && headerStyle.verticalAlign === 'middle',
            softerMarkers: Math.abs(markerIcon - markerBackground) < Math.abs(secondary - markerBackground),
            paddedMarkers: columnMarker.width === '28px' && rowMarker.height === '28px',
            roundedMarkers: columnMarker.borderRadius === '10px' && rowMarker.borderRadius === '10px',
            roundedGrid: parseFloat(tableStyle.borderRadius) > 0 && tableStyle.clipPath.includes('round') &&
                getComputedStyle(cell.closest('tbody')).clipPath.includes('round') &&
                tableStyle.borderSpacing === '1px' && gridBorder > 0 && gridBorder <= 1 &&
                tableStyle.borderTopColor === tableStyle.backgroundColor,
            compact: parseFloat(cellStyle.paddingTop) < parseFloat(cellStyle.paddingLeft) &&
                cellStyle.paddingTop === '3px' && paragraphStyle.marginBlock === '0px',
            customColorPreserved: getComputedStyle(coloredCell).backgroundColor === 'rgb(224, 49, 49)',
        };
        return Object.values(checks).every(Boolean) ? 'verified' : JSON.stringify({checks, body, header, border});
        """, arguments: configuration.arguments)
        #expect(result == "verified")
    }

    @Test
    func `focused table cell uses the palette brand and follows the cursor`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let configuration = TiptapConfiguration(
            palette: .forest, environment: EnvironmentValues(), bodySize: 17, headingSize: 22,
        )
        let result = try await host.run("""
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        const html = '<table><tr><th>Heading</th><td>Body</td></tr></table><p><a href="/example">Outside</a></p>';
        bridge.loadDocument(html, 'table-focus');
        const editor = bridge.editor;
        const root = editor.view.dom;
        const focusedCell = () => root.querySelector('.focused-table-cell');
        const brandSample = document.createElement('span');
        brandSample.style.color = configuration.theme.brand;
        const brand = brandSample.style.color;
        const hasBrandOutline = () => {
            const shadow = getComputedStyle(focusedCell()).boxShadow;
            return shadow.includes(brand) && shadow.includes('2px');
        };
        const before = editor.getHTML();

        editor.view.focus();
        const headingOutlined = focusedCell()?.textContent === 'Heading' && hasBrandOutline();
        function select(text) {
            editor.state.doc.descendants((node, position) => {
                if (node.isText && node.text === text) editor.commands.setTextSelection(position);
            });
        }
        select('Body');
        const bodyOutlined = focusedCell()?.textContent === 'Body' && hasBrandOutline();
        root.blur();
        const blurred = getComputedStyle(focusedCell()).boxShadow === 'none';
        select('Outside');
        const cleared = focusedCell() === null;
        const checks = {headingOutlined, bodyOutlined, blurred, cleared, htmlUnchanged: editor.getHTML() === before};
        return Object.values(checks).every(Boolean) ? 'verified' : JSON.stringify(checks);
        """, arguments: configuration.arguments)
        #expect(result == "verified")
    }

    @Test
    func `table handles sit on the table border and wide tables scroll independently`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let result = try await host.run(Self.tableControlsLayoutScript, arguments: Self.configuration.arguments)
        #expect(result == "verified")
    }

    @Test
    func `tables fit short text and wrap long content within scrollable columns`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let result = try await host.run("""
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        const root = bridge.editor.view.dom;
        document.body.style.width = '352px';
        const sentence = 'Texto largo con varias palabras que deberían ajustarse en los espacios. '.repeat(40);
        const url = 'https://example.com/' + 'a'.repeat(160);
        const twoColumns = '<tr><th>Responsable</th><th>Estado</th></tr><tr><td>Ana</td><td>En curso</td></tr>';
        bridge.loadDocument('<table>' + twoColumns + '</table>', 'short-table');
        const wrapper = () => root.querySelector('.tableWrapper');
        function lineCount(node) {
            const range = document.createRange();
            range.selectNodeContents(node);
            return new Set([...range.getClientRects()].filter(rect => rect.width > 0).map(rect => rect.top)).size;
        }

        await Promise.resolve();
        const narrowFits = wrapper().scrollWidth === wrapper().clientWidth;
        const shortValuesStayWhole = [...root.querySelectorAll('th > p, td > p')].every(p => lineCount(p) === 1);
        const headerCells = '<th>Responsable</th><th>Instrucciones</th><th>Documentación</th>';
        const longCells = '<td>Ana</td><td>' + sentence + '</td><td><a href="' + url + '">' + url + '</a></td>';
        bridge.loadDocument('<table><tr>' + headerCells + '</tr><tr>' + longCells + '</tr></table>', 'wide-table');

        await Promise.resolve();
        const pageFits = document.body.scrollWidth === document.body.clientWidth;
        const wideScrolls = wrapper().scrollWidth > wrapper().clientWidth && pageFits;
        const headersStayWhole = [...root.querySelectorAll('th > p')].every(p => lineCount(p) === 1);
        const [description, link] = [...root.querySelectorAll('td > p')].slice(1);
        const longContentWraps = [description, link].every(p => lineCount(p) > 1 && p.scrollWidth === p.clientWidth);
        const cappedContent = [description, link].every(p =>
            p.clientWidth <= parseFloat(getComputedStyle(p).fontSize) * 14
        );
        wrapper().scrollLeft = wrapper().scrollWidth;
        const checks = { narrowFits, shortValuesStayWhole, wideScrolls, headersStayWhole, longContentWraps,
            cappedContent, reachesEnd: wrapper().scrollLeft > 0 };
        return Object.values(checks).every(Boolean) ? 'verified' : JSON.stringify(checks);
        """, arguments: Self.configuration.arguments)
        #expect(result == "verified")
    }

    @Test
    func `tables align with prose when they fit and wide tables fade toward hidden columns`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let result = try await host.run("""
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        document.body.style.width = '352px';
        const row = count => '<table><tr>' + '<td>Cell</td>'.repeat(count) + '</tr></table>';
        bridge.loadDocument('<p>Text</p>' + row(2) + row(6), 'table-bleed');
        const editor = bridge.editor;
        await Promise.resolve();
        const [narrow, wide] = editor.view.dom.querySelectorAll('.table-shell');
        const [narrowViewport, wideViewport] = [narrow, wide].map(shell => shell.firstElementChild);
        const text = editor.view.dom.querySelector('p').getBoundingClientRect();
        const page = document.body.getBoundingClientRect();
        const narrowBox = narrowViewport.querySelector('table').getBoundingClientRect();
        const wideBox = wideViewport.getBoundingClientRect();
        const near = (first, second) => Math.abs(first - second) < 1;
        const editorInset = near(text.left - page.left, 24) && near(page.right - text.right, 24);
        const fade = (shell, side) => getComputedStyle(shell, side);
        const visible = (shell, side) => fade(shell, side).content !== 'none';
        const edges = () => [visible(wide, '::before'), visible(wide, '::after')].join(',');
        function scrollTo(offset) {
            wideViewport.scrollLeft = offset;
            wideViewport.dispatchEvent(new Event('scroll'));
        }

        const narrowStaysInset = near(narrowBox.left, text.left) && near(narrowBox.right, text.right);
        const narrowHasNoFades = !visible(narrow, '::before') && !visible(narrow, '::after');
        const wideReachesEdges = near(wideBox.left, page.left) && near(wideBox.right, page.right);
        const partiallyVisible = [...wideViewport.querySelectorAll('td')].some(cell => {
            const rect = cell.getBoundingClientRect();
            return rect.left < wideBox.right && rect.right > wideBox.right;
        });
        const start = edges();
        const wideStartsAtText = near(wideViewport.querySelector('table').getBoundingClientRect().left, text.left);
        const rightFade = fade(wide, '::after');
        const isGradient = rightFade.width === '44px' && rightFade.backgroundImage.includes('linear-gradient') &&
            rightFade.boxShadow === 'none' && rightFade.pointerEvents === 'none';
        const end = wideViewport.scrollWidth - wideViewport.clientWidth;
        scrollTo(end / 2);
        const middle = edges();
        scrollTo(end);
        const finish = edges();

        document.body.style.width = '720px';
        const lastCell = wide.querySelector('td:last-child > p');
        editor.commands.setTextSelection(editor.view.posAtDOM(lastCell, 0));
        await Promise.resolve();
        const fittedGrid = wideViewport.querySelector('table').getBoundingClientRect();
        const resizedText = editor.view.dom.querySelector('p').getBoundingClientRect();
        const resetWhenFitting = !visible(wide, '::before') && !visible(wide, '::after') &&
            near(fittedGrid.left, resizedText.left) && near(fittedGrid.right, resizedText.right);
        const checks = { editorInset, narrowStaysInset, narrowHasNoFades, wideReachesEdges,
            wideStartsAtText, partiallyVisible, isGradient,
            fadesFollowScroll: start === 'false,true' && middle === 'true,true' && finish === 'true,false',
            resetWhenFitting };
        return Object.values(checks).every(Boolean) ? 'verified' : JSON.stringify(checks);
        """, arguments: Self.configuration.arguments)
        #expect(result == "verified")
    }

    @Test
    func `native table requests track the selected cell and reject stale commands`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let result = try await host.run("""
        let current;
        const feedback = [];
        Object.defineProperty(window, 'webkit', { value: {
            messageHandlers: {
                editorTableControls: { postMessage: state => { current = state; } },
                editorFeedback: { postMessage: event => feedback.push(event.action) },
            }
        } });
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        const source = '<table><tr><th>A</th><th>B</th></tr><tr><td>C</td><td>D</td></tr></table>';
        bridge.loadDocument(source, 'table-menu');
        const editor = bridge.editor;
        const root = editor.view.dom;
        root.style.width = '320px';
        editor.view.focus();
        const settle = () => new Promise(resolve => setTimeout(resolve, 0));
        await settle();
        const rows = () => [...root.querySelector('table').rows].map(row =>
            [...row.cells].map(cell => cell.textContent).join('')).join('/');
        const caret = () => editor.state.selection.$head.parent.textContent;
        const choose = async (axis, action) => {
            const applied = bridge.executeTableAction(current.documentID, current.requestID, axis, action);
            await settle();
            return applied;
        };
        const checks = [];
        checks.push(!current.column.enabled.includes('moveBefore'), current.column.enabled.includes('moveAfter'));
        const stale = current.requestID;
        checks.push(await choose('column', 'moveAfter'), rows() === 'BA/DC', caret() === 'A');
        checks.push(!bridge.executeTableAction('table-menu', stale, 'column', 'remove'));
        checks.push(await choose('column', 'moveBefore'), rows() === 'AB/CD');
        checks.push(await choose('row', 'moveAfter'), rows() === 'CD/AB', caret() === 'A');
        checks.push(await choose('row', 'moveBefore'), rows() === 'AB/CD');
        checks.push(await choose('column', 'insertBefore'), await choose('column', 'insertAfter'));
        checks.push(await choose('row', 'insertBefore'), await choose('row', 'insertAfter'));
        const table = root.querySelector('table');
        checks.push(table.rows.length === 4, table.rows[1].cells.length === 4, caret() === 'A');
        checks.push(await choose('column', 'remove'), table.rows[1].cells.length === 3);
        checks.push(await choose('row', 'remove'), table.rows.length === 3);

        bridge.loadDocument('<table><tr><td>Only cell</td></tr></table>', 'single-cell');
        editor.view.focus();
        await settle();
        checks.push(!current.row.enabled.includes('remove'), !current.column.enabled.includes('moveAfter'));
        checks.push(!bridge.executeTableAction('table-menu', stale, 'column', 'remove'));
        checks.push(feedback.join(',') === [
            'tableAxisInserted', 'tableAxisInserted', 'tableAxisInserted', 'tableAxisInserted',
            'tableContentRemoved', 'tableContentRemoved',
        ].join(','));
        return checks.every(Boolean) ? 'verified' : JSON.stringify({checks, current, feedback});
        """, arguments: Self.configuration.arguments)
        #expect(result == "verified")
    }

    @Test
    func `native table handle buttons reach the minimum touch size around small handles`() throws {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 402, height: 600))
        let json = """
        {"documentID": "\(UUID().uuidString)", "requestID": 1,
         "row": {"frame": {"x": 16, "y": 100, "width": 16, "height": 24}, "enabled": ["remove"]},
         "column": {"frame": {"x": 80, "y": 60, "width": 24, "height": 16}, "enabled": ["remove"]}}
        """
        let state = try JSONDecoder().decode(TiptapTableControlState.self, from: Data(json.utf8))
        let controls = TiptapTableControls()
        controls.update(state, in: webView) { _, _, _ in }
        defer { controls.remove() }

        #if os(iOS)
        let buttons = webView.subviews.compactMap { $0 as? UIButton }
        #else
        let buttons = webView.subviews.compactMap { $0 as? NSButton }
        #endif
        let frames = buttons.map(\.frame).sorted { $0.minX < $1.minX }
        let minimum = TiptapTableControls.minimumTouchTarget
        #expect(frames == [
            CGRect(x: 24 - minimum / 2, y: 112 - minimum / 2, width: minimum, height: minimum),
            CGRect(x: 92 - minimum / 2, y: 68 - minimum / 2, width: minimum, height: minimum),
        ])
    }

    @Test
    func `rejected native table actions report a failure without changing the document`() async throws {
        let document = RichTextEditor.Document(html: "<table><tr><td>A</td><td>B</td></tr></table>")
        let events = EditorEvents()
        var failure: TiptapWebView.CommandFailure?
        let editor = TiptapWebView(
            configuration: Self.configuration,
            command: nil,
            document: document,
            hapticPresenter: NoopHapticFeedback(),
        ) { update in
            switch update {
            case let .event(event):
                events.values.append(event)
            case let .commandFailure(commandFailure):
                failure = commandFailure
            case .presentation, .linkBegan, .linkFinished:
                break
            }
        }
        let coordinator = editor.makeCoordinator()
        let webView = coordinator.makeWebView()
        defer { coordinator.detach(webView) }
        let host = WebViewTestHost(webView: webView)
        try await events.wait(for: .ready(documentID: document.id))
        let readHTML = "return window.editorBridge.editor.getHTML()"
        let original = try await host.run(readHTML)

        coordinator.executeTableAction(.column, action: .remove, requestID: -1, documentID: document.id, in: webView)

        let deadline = ContinuousClock.now + webViewLoadTimeout
        while failure == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(failure == .tableAction)
        #expect(try await host.run(readHTML) == original)
    }

    @Test
    func `column actions reveal the caret after insert move and delete`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let result = try await host.run("""
        let current;
        Object.defineProperty(window, 'webkit', { value: {
            messageHandlers: { editorTableControls: { postMessage: state => { current = state; } } }
        } });
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        const cells = Array.from({length: 6}, (_, i) => '<td><p>Column ' + i + '</p></td>').join('');
        bridge.loadDocument('<table><tr>' + cells + '</tr></table>', 'wide-table');
        const editor = bridge.editor;
        const view = editor.view;
        view.dom.style.width = '320px';
        const wrapper = view.dom.querySelector('.tableWrapper');
        const lastCell = wrapper.querySelector('td:last-child p');
        editor.commands.setTextSelection(view.posAtDOM(lastCell, 0) + 1);
        view.focus();
        wrapper.scrollLeft = wrapper.scrollWidth - wrapper.clientWidth - 40;

        const caretIsVisible = () => {
            const clip = wrapper.getBoundingClientRect();
            const caret = view.coordsAtPos(editor.state.selection.head);
            return caret.left >= clip.left && caret.right <= clip.right;
        };
        const selectedText = () => editor.state.selection.$head.parent.textContent;
        const choose = async action => {
            await new Promise(resolve => setTimeout(resolve, 0));
            return bridge.executeTableAction(current.documentID, current.requestID, 'column', action);
        };
        const before = wrapper.scrollLeft;
        const checks = {
            initiallyVisible: caretIsVisible(),
            insertKeepsCaret: await choose('insertBefore') && selectedText() === 'Column 5' &&
                wrapper.scrollLeft > before && caretIsVisible(),
            moveKeepsCaret: await choose('moveBefore') && selectedText() === 'Column 5' && caretIsVisible(),
            deleteSelectsNeighbor: await choose('remove') && selectedText() === '' && caretIsVisible(),
        };
        return Object.values(checks).every(Boolean) ? 'verified' : JSON.stringify({checks, current});
        """, arguments: Self.configuration.arguments)
        #expect(result == "verified")
    }

    @Test
    func `brand checklist circles align with the first text line and toggle independently`() async throws {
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
        <p><s>Explicit strikethrough</s></p>
        """
        var arguments = Self.configuration.arguments
        arguments["html"] = html
        let result = try await host.run(Self.checklistLayoutScript, arguments: arguments)
        #expect(result == "verified")
    }

    @Test
    func `horizontal rules render as a faint single line`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let result = try await host.run("""
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        bridge.loadDocument('<p>Above</p><hr><p>Below</p>', 'divider');
        const rule = bridge.editor.view.dom.querySelector('hr');
        const style = getComputedStyle(rule);
        const context = document.createElement('canvas').getContext('2d');
        context.fillStyle = style.backgroundColor;
        context.fillRect(0, 0, 1, 1);
        const alpha = context.getImageData(0, 0, 1, 1).data[3] / 255;
        const height = rule.getBoundingClientRect().height;
        return height === 1 && alpha > 0 && alpha < 0.15
            ? 'verified' : JSON.stringify({height, alpha});
        """, arguments: Self.configuration.arguments)
        #expect(result == "verified")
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
        try await events.wait(for: .snapshotPending(documentID: next.id, isPending: false))
        #expect(events.values.suffix(3) == [
            .snapshotPending(documentID: next.id, isPending: true),
            .changed(documentID: next.id, html: html),
            .snapshotPending(documentID: next.id, isPending: false),
        ])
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
        #expect(events.values == [
            .ready(documentID: original.id),
            .snapshotPending(documentID: original.id, isPending: true),
            .changed(documentID: original.id, html: editedHTML),
            .snapshotPending(documentID: original.id, isPending: false),
        ])
    }

    @Test(arguments: ["caret", "panel", "reading", "below", "drag", "sized", "consecutive"])
    func `preview layout preserves the visible text when an image loads`(mode: String) async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 420), configuration: configuration)
        let host = WebViewTestHost(webView: webView)
        try await host.load(#require(TiptapAssets.indexURL))
        let result = try await host.run(Self.imageScrollScript, arguments: Self.configuration.arguments.merging(
            ["mode": mode], uniquingKeysWith: { _, mode in mode },
        ))
        #expect(result == "verified")
    }

    @Test
    func `formatting actions give selection feedback for each activation`() {
        let state = TiptapEditorState(
            focused: false, toolbarActive: true, isEmpty: false, formatPanelOpen: true,
            hasTextSelection: false, canLink: false, editingLink: false, inTable: false, hasHeaderRow: false,
            active: [], availableCommands: [.bold, .indent], availableBlockStyles: [.paragraph, .heading1],
            blockStyle: .paragraph, documentID: UUID(),
        )
        let actions: [TiptapFormattingCommand] = [
            .button(.bold), .blockStyle(.heading1), .button(.indent), .button(.indent),
        ]
        let haptics = EditorHaptics()
        var dispatched: [TiptapFormattingCommand] = []
        let bar = TiptapFormattingBar(state: state, imageMenu: nil, hapticPresenter: haptics) {
            dispatched.append($0)
        }

        for action in actions {
            bar.performPanelAction(action)
        }

        #expect(dispatched == actions)
        #expect(haptics.played == Array(repeating: .selection, count: actions.count))
    }

    @Test
    func `the native bridge plays haptics for applied edits in the current document`() async throws {
        let document = RichTextEditor.Document(html: """
        <p>#</p>
        <ul data-type="taskList"><li data-type="taskItem"><p>Milk</p></li></ul>
        <table><tr><td><p>Cell</p></td></tr></table>
        """)
        let events = EditorEvents()
        let haptics = EditorHaptics()
        let coordinator = Self.editor(document, events: events, hapticPresenter: haptics).makeCoordinator()
        let webView = coordinator.makeWebView()
        defer { coordinator.detach(webView) }
        let host = WebViewTestHost(webView: webView)
        try await events.wait(for: .ready(documentID: document.id))

        _ = try await host.run("""
        const bridge = window.editorBridge;
        const editor = bridge.editor;
        window.webkit.messageHandlers.editorFeedback.postMessage({
            documentID: staleDocumentID, action: 'checklistToggled',
        });
        editor.commands.setTextSelection(2);
        editor.view.someProp('handleTextInput', handle => handle(editor.view, 2, 2, ' '));
        editor.view.dom.querySelector('input[type="checkbox"]').click();
        const cell = editor.view.dom.querySelector('td p');
        editor.commands.setTextSelection(editor.view.posAtDOM(cell, 0));
        bridge.execute('deleteTable', documentID);
        return 'edited';
        """, arguments: ["documentID": document.id.uuidString, "staleDocumentID": UUID().uuidString])

        let request = UUID()
        coordinator.update(webView, with: Self.editor(
            document, events: events, finalizationRequest: request, hapticPresenter: haptics,
        ))
        try await events.wait(for: .finalizationFinished(requestID: request, captured: true))
        #expect(haptics.played == [.selection, .light, .medium])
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
    func `re-enabling the editor resumes the caret only for an active editing session`() async throws {
        let document = RichTextEditor.Document(html: "<p>hello world</p>")
        let events = EditorEvents()
        let coordinator = Self.editor(document, events: events).makeCoordinator()
        let webView = coordinator.makeWebView()
        defer { coordinator.detach(webView) }
        let host = WebViewTestHost(webView: webView)
        try await events.wait(for: .ready(documentID: document.id))
        let focusState = """
        const editor = window.editorBridge.editor;
        await new Promise(resolve => setTimeout(resolve, 50));
        return (document.activeElement === editor.view.dom) + ':' + editor.state.selection.head;
        """

        _ = try await host.run("""
        const editor = window.editorBridge.editor;
        editor.view.focus();
        editor.commands.setTextSelection(6);
        await new Promise(resolve => setTimeout(resolve, 50));
        return 'editing';
        """)
        // A picker pauses the editor, then the editor becomes available again.
        coordinator.update(webView, with: Self.editor(document, events: events, isEditable: false))
        #expect(try await host.run(focusState) == "false:6")
        coordinator.update(webView, with: Self.editor(document, events: events))
        #expect(try await host.run(focusState) == "true:6")

        _ = try await host.run("""
        window.editorBridge.execute('dismissKeyboard', documentID);
        await new Promise(resolve => setTimeout(resolve, 50));
        return 'dismissed';
        """, arguments: ["documentID": document.id.uuidString])
        coordinator.update(webView, with: Self.editor(document, events: events, isEditable: false))
        coordinator.update(webView, with: Self.editor(document, events: events))
        #expect(try await host.run(focusState) == "false:6")
    }

    @Test
    func `finalization returns the latest formatted HTML while the snapshot is pending`() async throws {
        let document = RichTextEditor.Document(html: "<p>Before</p>")
        let events = EditorEvents()
        let coordinator = Self.editor(document, events: events).makeCoordinator()
        let webView = coordinator.makeWebView()
        defer { coordinator.detach(webView) }
        let host = WebViewTestHost(webView: webView)
        try await events.wait(for: .ready(documentID: document.id))

        webView.configuration.userContentController.removeScriptMessageHandler(forName: "editorSnapshot")
        _ = try await host.run("""
        window.editorBridge.editor.commands.insertContentAt(7, '!');
        return 'edited';
        """)
        let pending = RichTextEditor.Event.snapshotPending(documentID: document.id, isPending: true)
        try await events.wait(for: pending)
        #expect(events.values == [.ready(documentID: document.id), pending])

        let request = UUID()
        let command = TiptapCommandRequest(documentID: document.id, command: .blockStyle(.heading2))
        coordinator.update(webView, with: Self.editor(
            document, events: events, command: command, finalizationRequest: request,
        ))
        let finished = RichTextEditor.Event.finalizationFinished(requestID: request, captured: true)
        try await events.wait(for: finished)
        #expect(events.values == [
            .ready(documentID: document.id),
            pending,
            .changed(documentID: document.id, html: "<h2>Before!</h2><p></p>"),
            .snapshotPending(documentID: document.id, isPending: false),
            finished,
        ])

        coordinator.update(webView, with: Self.editor(document, events: events))
        _ = try await host.run("""
        window.editorBridge.finalizeDocument = () => ({ html: '<p>Stale</p>', revision: 1 });
        return 'overridden';
        """)
        let retry = UUID()
        coordinator.update(webView, with: Self.editor(document, events: events, finalizationRequest: retry))
        try await events.wait(for: .finalizationFinished(requestID: retry, captured: false))
        #expect(events.values.count == 6)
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
        const reference = document.createElement('span');
        reference.style.backgroundColor = 'color-mix(in srgb, var(--brand) 30%, transparent)';
        document.body.append(reference);
        const selectionColor = getComputedStyle(reference).backgroundColor;
        reference.remove();
        const painted = highlight && getComputedStyle(highlight).backgroundColor === selectionColor;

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
        """, arguments: TiptapConfiguration(
            palette: .terminal, environment: EnvironmentValues(), bodySize: 17, headingSize: 22,
        ).arguments)
        #expect(result == "verified")
    }

    #if os(iOS)
    @Test
    func `native selection tint follows the active palette`() {
        let document = RichTextEditor.Document(html: "<p>Text to select</p>")
        let events = EditorEvents()
        let initial = Self.editor(document, events: events, palette: .standard)
        let coordinator = initial.makeCoordinator()
        let webView = coordinator.makeWebView()
        defer { coordinator.detach(webView) }
        let environment = EnvironmentValues()
        #expect(webView.tintColor == UIColor(cgColor: VikuPalette.standard.brand.resolve(in: environment).cgColor))

        let updated = Self.editor(document, events: events, palette: .terminal)
        coordinator.update(webView, with: updated)
        #expect(webView.tintColor == UIColor(cgColor: VikuPalette.terminal.brand.resolve(in: environment).cgColor))
    }
    #endif

    @Test
    func `format panel keeps a visible caret at the insertion point without focusing the editor`() async throws {
        let host = WebViewTestHost()
        try await host.load(#require(TiptapAssets.indexURL))
        let result = try await host.run("""
        const bridge = window.editorBridge;
        bridge.configure(configuration);
        const original = '<p>First paragraph</p>';
        bridge.loadDocument(original, 'format-caret');
        const editor = bridge.editor;
        const input = editor.view.dom;
        input.style.width = '360px';
        editor.commands.setTextSelection(6);
        editor.view.focus();
        bridge.execute('openFormatPanel', 'format-caret');
        const caret = () => input.querySelector('.format-caret');
        function caretIsVisibleAt(position, textBefore = '') {
            const marker = caret();
            if (!marker || editor.view.hasFocus()) return false;
            const style = getComputedStyle(marker);
            const precedingText = marker.previousSibling;
            if ((precedingText?.textContent ?? '') !== textBefore) return false;
            let expectedLeft = marker.parentElement.getBoundingClientRect().left;
            if (precedingText?.nodeType === Node.TEXT_NODE) {
                const range = document.createRange();
                range.setStart(precedingText, precedingText.length - 1);
                range.setEnd(precedingText, precedingText.length);
                expectedLeft = range.getBoundingClientRect().right;
            }
            return parseFloat(style.height) > 0 && style.borderInlineStartWidth === '2px' &&
                style.borderInlineStartColor !== 'rgba(0, 0, 0, 0)' &&
                editor.state.selection.head === position &&
                Math.abs(marker.getBoundingClientRect().left - expectedLeft) < 1;
        }
        const visibleWhileBlurred = caretIsVisibleAt(6, 'First') && caret().getAttribute('aria-hidden') === 'true';
        const openHTML = input.innerHTML;
        const originalPreserved = editor.getHTML() === original;
        bridge.execute('setBlockStyle', 'format-caret', 1);
        const heading = input.querySelector('h1');
        const movesWithFormatting = caretIsVisibleAt(6, 'First') && heading?.contains(caret()) &&
            heading.textContent === 'First paragraph' && !editor.getHTML().includes('format-caret');
        const formattedHTML = input.innerHTML;
        bridge.execute('closeFormatPanel', 'format-caret');
        const removedOnClose = !caret() && editor.view.hasFocus() && editor.state.selection.head === 6;
        bridge.loadDocument('<p></p>', 'empty');
        bridge.execute('openFormatPanel', 'empty');
        const visibleInEmptyParagraph = caretIsVisibleAt(1) && editor.getHTML() === '<p></p>';
        const checks = {
            visibleWhileBlurred, originalPreserved, movesWithFormatting, removedOnClose, visibleInEmptyParagraph,
        };
        return Object.values(checks).every(Boolean) ? 'verified' : JSON.stringify({checks, openHTML, formattedHTML});
        """, arguments: Self.configuration.arguments)
        #expect(result == "verified")
    }

    private static var configuration: TiptapConfiguration {
        TiptapConfiguration(palette: .standard, environment: EnvironmentValues(), bodySize: 17, headingSize: 22)
    }

    private static func editor(
        _ document: RichTextEditor.Document,
        events: EditorEvents,
        command: TiptapCommandRequest? = nil,
        finalizationRequest: UUID? = nil,
        loadImagePreview: RichTextEditor.ImagePreviewLoader? = nil,
        isEditable: Bool = true,
        hapticPresenter: HapticFeedbackPresenting = NoopHapticFeedback(),
        palette: VikuPalette = .standard,
    ) -> TiptapWebView {
        TiptapWebView(
            configuration: TiptapConfiguration(
                palette: palette, environment: EnvironmentValues(), bodySize: 17, headingSize: 22,
                isEditable: isEditable,
            ),
            command: command, finalizationRequest: finalizationRequest,
            document: document, loadImagePreview: loadImagePreview, hapticPresenter: hapticPresenter,
        ) { update in
            if case let .event(event) = update {
                events.values.append(event)
            }
        }
    }
}

private extension BundledEditorTests {
    static let imageScrollScript = #"""
    const bridge = window.editorBridge;
    bridge.configure(configuration);
    const decodes = [];
    const decode = HTMLImageElement.prototype.decode;
    HTMLImageElement.prototype.decode = function () {
        return new Promise(resolve => decodes.push(() => resolve(decode.call(this))));
    };
    const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="350" height="660"/>';
    const size = mode === 'sized' ? ' width="350" height="660"' : '';
    const image = '<img src="data:image/svg+xml;base64,' + btoa(svg) + '"' + size + '>';
    const target = '<p>Keep this text in place</p>';
    const images = mode === 'consecutive' ? image.repeat(2) : image;
    const content = mode === 'below' ? target + images : images + target;
    bridge.loadDocument('<p>Start</p>'.repeat(16) + content + '<p>After</p>'.repeat(30), 'image-anchor');
    const editor = bridge.editor;
    const paragraph = [...editor.view.dom.querySelectorAll('p')].find(p => p.textContent === 'Keep this text in place');
    const position = editor.view.posAtDOM(paragraph, 0) + 2;
    editor.commands.setTextSelection(position);
    if (['caret', 'below', 'drag', 'consecutive'].includes(mode)) editor.view.focus();
    if (mode === 'panel') bridge.execute('openFormatPanel', 'image-anchor');
    const settle = () => new Promise(resolve => setTimeout(resolve, 32));
    const previews = [...editor.view.dom.querySelectorAll('.editor-image')];
    const totalHeight = () => previews.reduce((height, preview) => height + preview.getBoundingClientRect().height, 0);
    await settle();
    window.scrollBy(0, paragraph.getBoundingClientRect().top - (mode === 'reading' ? 20 : 110));
    await settle();
    const before = paragraph.getBoundingClientRect().top;
    const initialScroll = window.scrollY;
    const initialHeight = totalHeight();
    const html = editor.getHTML();
    if (mode === 'drag') window.dispatchEvent(new Event('touchmove'));
    const deltas = [];
    for (const preview of previews) {
        decodes.shift()();
        for (let attempt = 0; preview.querySelector('img').hidden && attempt < 100; attempt++) {
            await new Promise(resolve => setTimeout(resolve, 10));
        }
        await settle();
        deltas.push(paragraph.getBoundingClientRect().top - before);
    }
    const growth = totalHeight() - initialHeight;
    const offset = window.scrollY - initialScroll;
    const preserved = mode === 'drag' ? Math.abs(offset) <= 1 && deltas[0] > 200
        : deltas.every(delta => Math.abs(delta) <= 1);
    const layout = mode === 'sized' ? Math.abs(growth) <= 1 : growth > 200;
    const expectedOffset = mode !== 'below' || Math.abs(offset) <= 1;
    const unchanged = editor.getHTML() === html && editor.state.selection.head === position;
    return before >= 0 && before < 180 && preserved && layout && expectedOffset && unchanged
        ? 'verified'
        : JSON.stringify({ mode, before, deltas, growth, offset, unchanged, focus: editor.view.hasFocus() });
    """#

    static let codeBlockLayoutScript = #"""
    const bridge = window.editorBridge;
    bridge.configure(configuration);
    document.body.style.width = '320px';
    const longLine = '    let value = "' + 'x'.repeat(100) + '";';
    const source = longLine + '\n    return value;';
    bridge.loadDocument('<pre><code>' + source + '</code></pre><p>' + longLine + '</p>', 'code');
    const editor = bridge.editor;
    const block = editor.view.dom.querySelector('pre');
    const code = block.querySelector('code');
    const toolbar = editor.view.dom.querySelector('.code-block-toolbar');
    const copy = toolbar.querySelector('button');
    const copyIcon = copy.querySelector('.code-copy-icon');
    const toolbarRect = toolbar.getBoundingClientRect();
    const initialBlockRect = block.getBoundingClientRect();
    const copyRect = copy.getBoundingClientRect();
    const paragraph = editor.view.dom.querySelector('p');
    function characterRect(element, offset) {
        const range = document.createRange();
        range.setStart(element.firstChild, offset);
        range.setEnd(element.firstChild, offset + 1);
        return range.getBoundingClientRect();
    }
    const first = characterRect(code, 4);
    const last = characterRect(code, longLine.length - 1);
    const next = characterRect(code, longLine.length + 5);
    const paragraphWraps = characterRect(paragraph, longLine.length - 1).top >
        characterRect(paragraph, 4).top;

    block.scrollLeft = block.scrollWidth;
    const viewport = block.getBoundingClientRect();
    const lastAfterScroll = characterRect(code, longLine.length - 1);
    const scrollsWithinBlock = block.scrollWidth > block.clientWidth && block.scrollLeft > 0 &&
        lastAfterScroll.right <= viewport.right && paragraph.getBoundingClientRect().left === viewport.left;

    editor.view.focus();
    editor.commands.setTextSelection(1 + longLine.length);
    block.scrollLeft = 0;
    editor.view.dispatch(editor.state.tr.insertText(' // edited').scrollIntoView());
    const caret = editor.view.coordsAtPos(editor.state.selection.head);
    const rightEdge = block.getBoundingClientRect().right;
    const saved = new DOMParser().parseFromString(editor.getHTML(), 'text/html');
    const context = document.createElement('canvas').getContext('2d');
    function channels(color) {
        context.clearRect(0, 0, 1, 1);
        context.fillStyle = color;
        context.fillRect(0, 0, 1, 1);
        return [...context.getImageData(0, 0, 1, 1).data].slice(0, 3);
    }
    const checks = {
        darkBackground: channels(getComputedStyle(block.parentElement).backgroundColor)
            .every(channel => channel < 64),
        lightText: channels(getComputedStyle(code).color).every(channel => channel > 224),
        compactFont: parseFloat(getComputedStyle(code).fontSize) < parseFloat(getComputedStyle(paragraph).fontSize),
        copyAboveCode: copy.textContent === configuration.codeLabels.copy &&
            toolbarRect.bottom <= initialBlockRect.top &&
            copyRect.right > initialBlockRect.left + initialBlockRect.width / 2,
        compactCopyToolbar: toolbarRect.height < 44 && copyIcon.getAttribute('aria-hidden') === 'true' &&
            copyIcon.getBoundingClientRect().width > 0,
        codeInset: getComputedStyle(block).paddingInlineStart === '12px' &&
            getComputedStyle(block).paddingBlockStart === '12px',
        longLineStaysTogether: first.top === last.top && last.right > viewport.right,
        explicitLineBreak: next.top > first.top && next.left === first.left,
        scrollsWithinBlock,
        paragraphWraps,
        caretStaysVisible: block.scrollLeft > 0 && caret.right <= rightEdge,
        preservesCode: saved.querySelector('pre code').textContent ===
            longLine + ' // edited\n    return value;',
    };
    return Object.values(checks).every(Boolean) ? 'verified' : JSON.stringify(checks);
    """#

    static let focusRevealSetupScript = """
    // An offscreen test view may suspend animation frames.
    window.requestAnimationFrame = callback => setTimeout(() => callback(performance.now()), 16);
    window.cancelAnimationFrame = clearTimeout;
    const bridge = window.editorBridge;
    bridge.configure(configuration);
    const html = Array.from({length: 24}, (_, index) => '<p>Line ' + (index + 1) + '</p>').join('');
    bridge.loadDocument(html, 'existing-description');
    const editor = bridge.editor;
    const caretPosition = editor.view.posAtDOM(editor.view.dom.children[13].firstChild, 3);
    editor.commands.setTextSelection(caretPosition);
    const startingScroll = reversesNativeScroll ? 40 : 0;
    window.scrollTo(0, startingScroll);
    // Focusing the DOM node directly leaves the browser's caret at the start of the document.
    // ProseMirror adopts that caret when a busy runner delivers `selectionchange` late.
    editor.view.focus();
    const caret = editor.view.coordsAtPos(caretPosition);
    const viewportBottom = visualViewport.offsetTop + visualViewport.height;
    window.editorScrollRequests = 0;
    const scrollBy = window.scrollBy.bind(window);
    window.scrollBy = options => {
        window.editorScrollRequests++;
        window.editorScrollBehavior = options.behavior;
        scrollBy({...options, behavior: 'auto'});
    };
    return editor.view.hasFocus() && window.scrollY === startingScroll &&
        caret.top > 325 && caret.bottom < viewportBottom ? 'ready' : 'invalid test geometry';
    """

    static let tableControlsLayoutScript = """
    const bridge = window.editorBridge;
    bridge.configure(configuration);
    const html = '<table><tr><th>A</th><th>B</th></tr><tr><td>C</td><td>D</td></tr></table><p>Outside</p>';
    bridge.loadDocument(html, 'table-controls');
    const editor = bridge.editor;
    const root = editor.view.dom;
    document.body.style.width = '320px';
    const wrapper = root.querySelector('.tableWrapper');
    const table = wrapper.querySelector('table');
    const columnMarker = wrapper.querySelector('.table-column-marker');
    const rowMarker = wrapper.querySelector('.table-row-marker');
    const outside = root.querySelector(':scope > p');
    const near = (first, second) => Math.abs(first - second) < 1;
    const visible = element => getComputedStyle(element).visibility === 'visible';
    const initialGrid = table.getBoundingClientRect();
    const hiddenBeforeFocus = !visible(columnMarker) && !visible(rowMarker);
    editor.view.focus();
    await Promise.resolve();
    const narrowFits = wrapper.scrollWidth === wrapper.clientWidth;
    const visibleOnFocus = visible(columnMarker) && visible(rowMarker);
    const activeGrid = table.getBoundingClientRect();
    const text = outside.getBoundingClientRect();
    const alignedWithText = near(activeGrid.left, text.left) && near(activeGrid.right, text.right) &&
        near(initialGrid.left, activeGrid.left) && near(initialGrid.right, activeGrid.right);
    const row = rowMarker.getBoundingClientRect();
    const column = columnMarker.getBoundingClientRect();
    const page = document.body.getBoundingClientRect();
    const rowHandleOnBorder = near(row.left + row.width / 2, activeGrid.left) && row.left - page.left >= 12;
    const columnHandleAbove = column.bottom <= activeGrid.top;
    const noAppendControls = wrapper.querySelector('button') === null;

    editor.state.doc.descendants((node, position) => {
        if (node.isText && node.text === 'D') editor.commands.setTextSelection(position);
    });
    await Promise.resolve();
    const cell = table.rows[1].cells[1].getBoundingClientRect();
    const followedColumn = columnMarker.getBoundingClientRect();
    const followedRow = rowMarker.getBoundingClientRect();
    const markersFollow = near(followedColumn.left + followedColumn.width / 2, cell.left + cell.width / 2) &&
        near(followedRow.top + followedRow.height / 2, cell.top + cell.height / 2);

    for (let added = 0; added < 4; added++) bridge.execute('addColumnAfter', 'table-controls');
    await Promise.resolve();
    const wideScrolls = wrapper.scrollWidth > wrapper.clientWidth &&
        document.body.scrollWidth === document.body.clientWidth;

    editor.commands.setTextSelection(editor.view.posAtDOM(outside, 0));
    const hiddenOutside = !visible(columnMarker) && !visible(rowMarker);
    const serialized = editor.getHTML();
    const checks = {
        hiddenBeforeFocus, visibleOnFocus, narrowFits, alignedWithText, rowHandleOnBorder, columnHandleAbove,
        noAppendControls, markersFollow, wideScrolls, hiddenOutside,
        controlsExcluded: !serialized.includes('table-row-marker') && !serialized.includes('table-column-marker'),
    };
    return Object.values(checks).every(Boolean) ? 'verified' : JSON.stringify(checks);
    """

    static let checklistLayoutScript = """
    window.editorBridge.configure(configuration);
    window.editorBridge.loadDocument(html, 'checklist-layout');
    const tiptap = window.editorBridge.editor;
    const editor = tiptap.view.dom;
    editor.style.width = '220px';
    editor.style.color = 'var(--brand)';
    const brand = getComputedStyle(editor).color;
    const items = [...editor.querySelectorAll('ul[data-type="taskList"] > li')];
    const inputs = items.map(item => item.querySelector(':scope > label > input'));
    const struck = getComputedStyle(editor.querySelector('s'));
    const matchesStrike = item => {
        const style = getComputedStyle(item.querySelector(':scope > div > p'));
        return style.color === struck.color && style.textDecorationLine === 'line-through';
    };
    const measure = () => items.map((item, index) => {
        const input = inputs[index];
        const checkbox = input.getBoundingClientRect();
        const style = getComputedStyle(input);
        const range = document.createRange();
        const paragraph = item.querySelector(':scope > div > p');
        range.selectNodeContents(paragraph);
        const lines = range.getClientRects();
        const firstLine = lines[0];
        const center = (checkbox.top + checkbox.bottom) / 2;
        const lineHeight = parseFloat(getComputedStyle(paragraph).lineHeight);
        const lineCenter = paragraph.getBoundingClientRect().top + lineHeight / 2;
        return {
            aligned: checkbox.right <= firstLine.left && Math.abs(center - lineCenter) < 0.5,
            frame: [checkbox.x, checkbox.y, checkbox.width, checkbox.height].join(','),
            lines: lines.length,
            circle: checkbox.width === checkbox.height && style.borderTopLeftRadius === '50%',
            brandBorder: style.borderTopColor === brand,
            thinBorder: parseFloat(style.borderTopWidth) < 2,
            fill: style.backgroundColor,
            enlarged: checkbox.width > parseFloat(getComputedStyle(editor).fontSize),
            mark: getComputedStyle(input, '::after').content !== 'none',
        };
    });
    const layouts = measure();
    const checkedOnly = matchesStrike(items[0]) && !matchesStrike(items[1]);
    const initialSelection = tiptap.state.selection;
    inputs[1].click();
    await new Promise(resolve => setTimeout(resolve, 50));
    const staysUnfocused = !tiptap.view.hasFocus() && tiptap.state.selection.eq(initialSelection);
    const bothChecked = measure();
    const toggle = inputs.every(input => input.type === 'checkbox' && input.checked &&
        getComputedStyle(input).backgroundColor === brand);
    const persisted = items.every(item => item.dataset.checked === 'true');
    const smallMark = parseFloat(getComputedStyle(inputs[1], '::after').blockSize) < 8;
    tiptap.view.focus();
    inputs[0].click();
    const parentUnchecked = measure();
    const staysFocused = tiptap.view.hasFocus();
    const saved = new DOMParser().parseFromString(tiptap.getHTML(), 'text/html');
    const checks = {
        wrapped: layouts[0].lines > 1,
        layout: layouts.length === 2 && layouts.every(layout => layout.aligned && layout.circle &&
            layout.brandBorder && layout.thinBorder),
        initialFills: layouts[0].fill === brand && layouts[1].fill === 'rgba(0, 0, 0, 0)',
        largerCircles: layouts.every(layout => layout.enlarged),
        markOnlyWhenChecked: layouts[0].mark && !layouts[1].mark && bothChecked.every(layout => layout.mark) &&
            !parentUnchecked[0].mark && parentUnchecked[1].mark,
        staysPut: [bothChecked, parentUnchecked].every(state =>
            state.every((layout, index) => layout.aligned && layout.frame === layouts[index].frame)),
        completedStyle: checkedOnly && !matchesStrike(items[0]) && matchesStrike(items[1]) &&
            !saved.querySelector('li s'),
        smallMark, toggle, persisted, staysUnfocused, staysFocused,
    };
    return Object.values(checks).every(Boolean) ? 'verified' :
        JSON.stringify({layouts, bothChecked, parentUnchecked, checks});
    """
}

/// Guards against a WebView that never loads. Tests run many WebViews in parallel, so a
/// busy CI runner can take well over 15 seconds to load one that works.
private let webViewLoadTimeout = Duration.seconds(60)

#if os(macOS)
/// Reports itself as key without appearing on screen. WebKit only dispatches focus events
/// to a page in a key window, and the test process is never the active app.
private final class FocusedWindow: NSWindow {
    override var isKeyWindow: Bool {
        true
    }
}
#endif

@MainActor
private final class WebViewTestHost: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    #if os(macOS)
    private let window: NSWindow
    #endif
    private var loading: CheckedContinuation<Void, any Error>?
    private var timeout: Task<Void, Never>?

    init(webView: WKWebView? = nil) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = webView ?? WKWebView(frame: .zero, configuration: configuration)
        self.webView = webView
        #if os(macOS)
        self.window = FocusedWindow(
            contentRect: webView.frame, styleMask: .borderless, backing: .buffered, defer: false,
        )
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(webView)
        window.makeFirstResponder(webView)
        #endif
        super.init()
    }

    func load(_ url: URL) async throws {
        webView.navigationDelegate = self
        try await withCheckedThrowingContinuation { continuation in
            loading = continuation
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: webViewLoadTimeout) } catch { return }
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
        let deadline = ContinuousClock.now + webViewLoadTimeout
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

@MainActor
private final class EditorHaptics: HapticFeedbackPresenting {
    private(set) var played: [HapticStyle] = []

    func play(_ style: HapticStyle) {
        played.append(style)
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

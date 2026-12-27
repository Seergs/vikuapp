import Foundation
import JavaScriptCore
import SwiftUI

/// What to color: a code block's text and the language it declares.
struct CodeHighlightRequest: Hashable {
    /// Longer blocks stay plain. Coloring them costs more time, memory and
    /// text layout than it's worth in a task description.
    static let maximumLineCount = 500
    /// Catches the few-lines-but-huge case, like minified code.
    static let maximumLength = 30000

    let code: String
    let language: String

    /// `nil` when the block should stay plain: no language, no code, or too
    /// much of it. Languages are never guessed, since short snippets are
    /// often mistaken for something else.
    init?(code: String, language: String?) {
        guard let language = language?.trimmingCharacters(in: .whitespaces).lowercased(),
              !language.isEmpty, !Self.plainLanguages.contains(language),
              !code.isEmpty, code.utf16.count <= Self.maximumLength,
              code.utf8.count(where: { $0 == UInt8(ascii: "\n") }) < Self.maximumLineCount
        else { return nil }
        self.code = code
        self.language = language
    }

    /// Declared languages that mean "no colors", so they never load the engine.
    private static let plainLanguages: Set = ["plaintext", "plain", "text", "txt"]
}

/// A stretch of code with a single color. `length` counts UTF-16 units.
struct CodeHighlightRun: Equatable {
    let length: Int
    let kind: CodeTokenKind
}

/// Colors code with the bundled Highlight.js build (`tools/rich-text-editor`).
///
/// An actor so the JavaScript engine always runs off the main thread, one block
/// at a time. The engine loads on the first request, so people without code
/// blocks never pay for it.
actor CodeHighlighter {
    static let shared = CodeHighlighter()

    private let cache = HighlightedCodeCache()
    private var highlightFunction: JSValue?

    /// A result that is ready to show right away, without waiting on the actor.
    nonisolated func cachedCode(for request: CodeHighlightRequest) -> AttributedString? {
        cache[request]
    }

    /// The colored code, or `nil` when the language isn't bundled, the engine
    /// fails, or the calling task was cancelled while waiting for its turn.
    func highlightedCode(for request: CodeHighlightRequest) -> AttributedString? {
        if let cached = cache[request] {
            return cached
        }
        guard !Task.isCancelled, let runs = runs(for: request),
              let highlighted = Self.attributedString(request.code, runs: runs)
        else { return nil }
        cache[request] = highlighted
        return highlighted
    }

    func runs(for request: CodeHighlightRequest) -> [CodeHighlightRun]? {
        guard let function = loadedHighlightFunction() else { return nil }
        let result = function.call(withArguments: [request.code, request.language])
        // A thrown JavaScript error stays on the context until it's cleared.
        function.context.exception = nil
        guard let values = result?.toArray(), values.count.isMultiple(of: 2) else { return nil }

        return stride(from: 0, to: values.count, by: 2).compactMap { index in
            guard let length = values[index] as? Int, let kind = values[index + 1] as? String else { return nil }
            return CodeHighlightRun(length: length, kind: CodeTokenKind(rawValue: kind) ?? .plain)
        }
    }

    private func loadedHighlightFunction() -> JSValue? {
        if let highlightFunction {
            return highlightFunction
        }
        guard let url = Bundle.module.url(forResource: "code-highlighter", withExtension: "js"),
              let script = try? String(contentsOf: url, encoding: .utf8),
              let context = JSContext()
        else { return nil }
        context.evaluateScript(script)
        guard let function = context.objectForKeyedSubscript("vikuHighlight"), function.isObject else { return nil }
        highlightFunction = function
        return function
    }

    /// `nil` if the runs don't cover `code` exactly: showing the block without
    /// colors beats showing altered code.
    static func attributedString(_ code: String, runs: [CodeHighlightRun]) -> AttributedString? {
        let source = code as NSString
        guard runs.allSatisfy({ $0.length >= 0 }), runs.reduce(0, { $0 + $1.length }) == source.length
        else { return nil }

        var result = AttributedString()
        var location = 0
        for run in runs {
            var piece = AttributedString(source.substring(with: NSRange(location: location, length: run.length)))
            piece.foregroundColor = VikuColor.codeToken(run.kind)
            result += piece
            location += run.length
        }
        return result
    }
}

/// `NSCache` is thread-safe and empties itself under memory pressure, which is
/// what makes the unchecked conformance sound.
private final class HighlightedCodeCache: @unchecked Sendable {
    private final class Key: NSObject {
        let request: CodeHighlightRequest

        init(_ request: CodeHighlightRequest) {
            self.request = request
        }

        override var hash: Int {
            request.hashValue
        }

        override func isEqual(_ object: Any?) -> Bool {
            (object as? Key)?.request == request
        }
    }

    private final class Entry {
        let code: AttributedString

        init(_ code: AttributedString) {
            self.code = code
        }
    }

    private let storage: NSCache<Key, Entry> = {
        let cache = NSCache<Key, Entry>()
        cache.countLimit = 50
        return cache
    }()

    subscript(request: CodeHighlightRequest) -> AttributedString? {
        get { storage.object(forKey: Key(request))?.code }
        set {
            if let newValue {
                storage.setObject(Entry(newValue), forKey: Key(request))
            } else {
                storage.removeObject(forKey: Key(request))
            }
        }
    }
}

import Foundation
import SwiftUI
import Testing
@testable import VikuDesignSystem

struct CodeHighlightRequestTests {
    @Test(arguments: [nil, "", " ", "plaintext", "Text"])
    func `a block without a real language stays plain`(_ language: String?) {
        #expect(CodeHighlightRequest(code: "let a = 1", language: language) == nil)
    }

    @Test func `language names ignore case`() {
        #expect(CodeHighlightRequest(code: "a", language: "Swift")?.language == "swift")
    }

    @Test func `blocks over the line limit stay plain`() {
        let limit = CodeHighlightRequest.maximumLineCount
        let longest = Array(repeating: "a", count: limit).joined(separator: "\n")
        #expect(CodeHighlightRequest(code: longest, language: "swift") != nil)
        #expect(CodeHighlightRequest(code: longest + "\na", language: "swift") == nil)
    }

    @Test func `a huge single line stays plain`() {
        let code = String(repeating: "a", count: CodeHighlightRequest.maximumLength + 1)
        #expect(CodeHighlightRequest(code: code, language: "js") == nil)
    }
}

struct CodeHighlighterTests {
    private func request(_ code: String, _ language: String) throws -> CodeHighlightRequest {
        try #require(CodeHighlightRequest(code: code, language: language))
    }

    @Test func `the bundled engine splits code by kind`() async throws {
        let runs = try await CodeHighlighter().runs(for: request("let a = 1 // one", "swift"))
        #expect(runs == [
            CodeHighlightRun(length: 3, kind: .keyword),
            CodeHighlightRun(length: 5, kind: .plain),
            CodeHighlightRun(length: 1, kind: .number),
            CodeHighlightRun(length: 1, kind: .plain),
            CodeHighlightRun(length: 6, kind: .comment),
        ])
    }

    @Test func `coloring never changes the code`() async throws {
        let code = "let s = \"👩‍💻 ñ <&>\"\r\n\tprint(s) // 日本"
        let result = try #require(await CodeHighlighter().highlightedCode(for: request(code, "swift")))
        #expect(String(result.characters) == code)
        #expect(result.runs.contains { $0.foregroundColor != nil })
    }

    @Test func `an unknown language gives no result and later requests still work`() async throws {
        let highlighter = CodeHighlighter()
        #expect(try await highlighter.highlightedCode(for: request("graph TD", "mermaid")) == nil)
        #expect(try await highlighter.highlightedCode(for: request("a = 1", "python")) != nil)
    }

    @Test func `a finished result is available synchronously`() async throws {
        let highlighter = CodeHighlighter()
        let request = try request("SELECT 1", "sql")
        #expect(highlighter.cachedCode(for: request) == nil)
        let result = await highlighter.highlightedCode(for: request)
        #expect(result != nil)
        #expect(highlighter.cachedCode(for: request) == result)
    }

    @Test func `runs that do not cover the code are rejected`() {
        let runs = [CodeHighlightRun(length: 2, kind: .keyword)]
        #expect(CodeHighlighter.attributedString("abc", runs: runs) == nil)
    }
}

struct CodeTokenContrastTests {
    private func luminance(_ hex: UInt32) -> Double {
        ContrastRatio.luminance(
            red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
        )
    }

    private func luminance(_ color: Color) -> Double {
        let resolved = color.resolve(in: EnvironmentValues())
        return ContrastRatio.luminance(
            red: Double(resolved.red), green: Double(resolved.green), blue: Double(resolved.blue),
        )
    }

    @Test(arguments: CodeTokenKind.allCases)
    func `code colors meet normal text contrast on every theme`(_ kind: CodeTokenKind) {
        guard let appearance = kind.appearance else { return }
        // The first surface of each list stands in for the standard theme's
        // translucent field, as in `DateHighlightContrastTests`.
        let lightFields = [luminance(0xDFDFE2)] + [VikuPalette.warm, .forest].map { luminance($0.fieldBackground) }
        let darkFields = [luminance(0x434343)] + [
            VikuPalette.nord, .solarized, .cyberpunk, .terminal, .vaporwave,
        ].map { luminance($0.fieldBackground) }

        for field in lightFields {
            #expect(ContrastRatio.ratio(luminance(appearance.light), field) >= 4.5)
        }
        for field in darkFields {
            #expect(ContrastRatio.ratio(luminance(appearance.dark), field) >= 4.5)
        }
    }
}

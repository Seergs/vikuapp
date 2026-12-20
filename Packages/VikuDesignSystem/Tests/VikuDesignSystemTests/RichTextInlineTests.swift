import SwiftUI
import Testing
@testable import VikuDesignSystem

struct RichTextInlineTests {
    @Test
    func `rendered links stay tappable and display an underline`() throws {
        let blocks = RichText.parse(#"<p>Read <strong><a href="https://vikunja.io">the guide</a></strong>.</p>"#)
        let block = try #require(blocks.first)
        guard case let .paragraph(runs) = block else {
            Issue.record("Expected a paragraph")
            return
        }

        let text = RichTextInline.attributedString(
            runs,
            baseFont: .body,
            inlineCodeBackground: .clear,
            strikethroughText: .clear,
        )
        let linkedRun = try #require(text.runs.first { $0.link != nil })
        #expect(String(text.characters[linkedRun.range]) == "the guide")
        #expect(linkedRun.link?.absoluteString == "https://vikunja.io")
        #expect(linkedRun.underlineStyle == .single)
        #expect(linkedRun.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        #expect(text.runs.filter { $0.link == nil }.allSatisfy { $0.underlineStyle == nil })
    }
}

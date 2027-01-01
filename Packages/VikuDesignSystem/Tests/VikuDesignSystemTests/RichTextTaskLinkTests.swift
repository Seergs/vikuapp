import SwiftUI
import Testing
@testable import VikuDesignSystem

struct RichTextTaskLinkTests {
    private static let href = "https://tasks.example.com/tasks/12"
    private static let anchor = #"<a href="\#(href)">\#(href)</a>"#
    private static let done = RichTextTaskLink(identifier: "VIKU-3", title: "Ship it", isDone: true)
    private static let open = RichTextTaskLink(identifier: nil, title: "Ship it", isDone: false)

    private func runs(_ html: String) throws -> [RichTextRun] {
        guard case let .paragraph(runs) = try #require(RichText.parse(html).first) else {
            Issue.record("Expected a paragraph")
            return []
        }
        return runs
    }

    private func text(_ html: String, task: RichTextTaskLink) throws -> AttributedString {
        try RichTextInline.attributedString(
            runs(html), baseFont: .body, inlineCodeBackground: .clear, strikethroughText: .gray,
            taskLinks: [Self.href: task],
        )
    }

    @Test
    func `a task link alone in its paragraph stands for the whole paragraph`() throws {
        let link = try runs("<p> \(Self.anchor) </p>").loneTaskLink(in: [Self.href: Self.done])
        #expect(link?.href == Self.href)
        #expect(link?.task == Self.done)
    }

    @Test(arguments: [
        "<p>See \(anchor)</p>",
        "<p>\(anchor) \(anchor)</p>",
        #"<p><a href="\#(href)">the release task</a></p>"#,
        #"<p><a href="https://vikunja.io">https://vikunja.io</a></p>"#,
    ])
    func `other paragraphs stay text`(html: String) throws {
        #expect(try runs(html).loneTaskLink(in: [Self.href: Self.done]) == nil)
    }

    @Test
    func `a task link in a sentence shows the task and keeps its destination`() throws {
        let text = try text("<p>See \(Self.anchor) first</p>", task: Self.done)
        #expect(String(text.characters) == "See VIKU-3\u{00A0}Ship it\u{00A0}✓ first")
        let struck = try #require(text.runs.first { $0.strikethroughStyle != nil })
        #expect(String(text.characters[struck.range]) == "Ship it")
        #expect(struck.link?.absoluteString == Self.href)
        #expect(text.runs.filter { $0.link == nil }.count == 2)
    }

    @Test
    func `an open task without an identifier shows only its title`() throws {
        let text = try text("<p>See \(Self.anchor)</p>", task: Self.open)
        #expect(String(text.characters) == "See Ship it")
        #expect(text.runs.allSatisfy { $0.strikethroughStyle == nil })
    }

    @Test
    func `text written for a task link stays as written`() throws {
        let text = try text(#"<p>See <a href="\#(Self.href)">the release</a></p>"#, task: Self.done)
        #expect(String(text.characters) == "See the release")
    }

    @Test
    func `collects link targets at every level`() {
        let blocks = RichText.parse("""
        <h2><a href="h">h</a></h2><ul><li><p><a href="li">x</a></p><ol><li><p><a href="ol">x</a></p></li></ol></li></ul>
        <ul data-type="taskList"><li data-checked="false" data-type="taskItem"><p><a href="t">x</a></p></li></ul>
        <blockquote><p><a href="q">x</a></p></blockquote>
        <table><tbody><tr><td><p><a href="td">x</a></p></td></tr></tbody></table><p>none</p>
        """)
        #expect(RichText.linkTargets(in: blocks) == ["h", "li", "ol", "t", "q", "td"])
    }

    @Test
    @MainActor
    func `a description with only task links needs another way to edit`() {
        let blocks = RichText.parse("<ul><li><p>\(Self.anchor)</p></li></ul>")
        #expect(RichTextView(blocks: blocks).hasTextTapTarget)
        #expect(!RichTextView(blocks: blocks, taskLinks: [Self.href: Self.open]).hasTextTapTarget)
    }
}

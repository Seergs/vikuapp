import Testing
@testable import VikuDesignSystem

@MainActor
struct RichTextChecklistProgressTests {
    @Test(arguments: [
        nil,
        "",
        "Plain text",
        "<ul><li>Ordinary bullet</li></ul>",
        #"<pre>&lt;ul data-type="taskList"&gt;</pre>"#,
    ] as [String?])
    func `descriptions without checkbox items have no progress`(_ html: String?) {
        #expect(RichText.checklistProgress(in: html) == nil)
    }

    @Test func `counts all checklists including nested items`() throws {
        let html = """
        <ul data-type="taskList">
          <li data-checked="true"><p>Pack</p>
            <ul data-type="taskList"><li data-checked="false"><p>Charger</p></li></ul>
          </li>
        </ul>
        <blockquote><ol><li><ul data-type="taskList">
          <li data-checked="true"><p>Print ticket</p></li>
        </ul></li></ol></blockquote>
        <ul><li>Ordinary bullet</li></ul>
        """
        let progress = try #require(RichText.checklistProgress(in: html))
        #expect(progress.completed == 2)
        #expect(progress.total == 3)
        #expect(progress.fractionCompleted == 2.0 / 3.0)
        #expect(!progress.isComplete)
    }

    @Test func `checking a box changes the progress for the edited HTML`() throws {
        let before = #"<ul data-type="taskList"><li data-checked="false"><p>Pack</p></li></ul>"#
        let pending = try #require(RichText.checklistProgress(in: before))
        #expect(pending.completed == 0)
        #expect(pending.fractionCompleted == 0)
        #expect(!pending.isComplete)

        guard case let .taskList(items) = RichText.parse(before).first else {
            Issue.record("Expected a task list")
            return
        }
        let index = try #require(items.first?.sourceTokenIndex)
        let after = try #require(RichText.togglingTaskItem(at: index, in: before))
        let complete = try #require(RichText.checklistProgress(in: after))
        #expect(complete.completed == 1)
        #expect(complete.total == 1)
        #expect(complete.fractionCompleted == 1)
        #expect(complete.isComplete)
        #expect(RichText.checklistProgress(in: before) == pending)
    }
}

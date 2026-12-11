@testable import Tasks
import Testing

struct TaskConflictTextDiffTests {
    private typealias Segment = TaskConflictTextDiff.Segment

    @Test
    func `added words are marked in place`() {
        let diff = TaskConflictTextDiff.compare("Prepare Q4 report for the board", to: "Prepare report")

        #expect(diff.segments == [
            Segment(text: "Prepare ", kind: .same),
            Segment(text: "Q4", kind: .added),
            Segment(text: " report ", kind: .same),
            Segment(text: "for the board", kind: .added),
        ])
    }

    @Test
    func `a replaced phrase reads as the old words then the new ones`() {
        let diff = TaskConflictTextDiff.compare(
            "share with the whole company now", to: "share with the leadership group now",
        )

        #expect(diff.segments == [
            Segment(text: "share with the ", kind: .same),
            Segment(text: "leadership group", kind: .removed),
            Segment(text: " ", kind: .same),
            Segment(text: "whole company", kind: .added),
            Segment(text: " now", kind: .same),
        ])
    }

    @Test
    func `a replaced word shows the removed word before the new one`() {
        let diff = TaskConflictTextDiff.compare("Prepare Q4 report", to: "Prepare quarterly report")

        #expect(diff.segments == [
            Segment(text: "Prepare ", kind: .same),
            Segment(text: "quarterly", kind: .removed),
            Segment(text: " ", kind: .same),
            Segment(text: "Q4", kind: .added),
            Segment(text: " report", kind: .same),
        ])
        #expect(diff.words(.removed) == "quarterly")
        #expect(diff.words(.added) == "Q4")
    }

    @Test
    func `identical or empty texts have no changes`() {
        #expect(!TaskConflictTextDiff.compare("Same text", to: "Same text").hasChanges)
        #expect(TaskConflictTextDiff.compare("", to: "").segments.isEmpty)
        let cleared = TaskConflictTextDiff.compare("", to: "Old notes")
        #expect(cleared.segments == [Segment(text: "Old notes", kind: .removed)])
    }

    @Test
    func `accented words compare as whole words`() {
        let diff = TaskConflictTextDiff.compare("Revisar el diseño", to: "Revisar el diseno")

        #expect(diff.words(.removed) == "diseno")
        #expect(diff.words(.added) == "diseño")
    }

    @Test
    func `an excerpt keeps the words around a change deep in the text`() {
        let base = "one two three four five six seven eight nine ten"
        let diff = TaskConflictTextDiff.compare(
            "one two three four five SIX seven eight nine ten", to: base,
        ).excerpt(context: 2)

        #expect(diff.segments == [
            Segment(text: "…", kind: .omitted),
            Segment(text: "four five ", kind: .same),
            Segment(text: "six", kind: .removed),
            Segment(text: " ", kind: .same),
            Segment(text: "SIX", kind: .added),
            Segment(text: " seven eight", kind: .same),
            Segment(text: "…", kind: .omitted),
        ])
    }

    @Test
    func `an excerpt leaves short unchanged text whole`() {
        let diff = TaskConflictTextDiff.compare("one two new", to: "one two").excerpt(context: 2)

        #expect(diff.segments == [
            Segment(text: "one two ", kind: .same),
            Segment(text: "new", kind: .added),
        ])
    }
}

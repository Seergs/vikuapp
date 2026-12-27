import Foundation
import Testing
import VikunjaCore
@testable import VikuUI

@MainActor
struct RelationTaskPickerSheetTests {
    @Test
    func `open tasks appear first and both groups keep their original order`() {
        let firstCompleted = VikunjaTask(id: 40, title: "Review", isDone: true, projectID: 1)
        let firstOpen = VikunjaTask(id: 30, title: "Draft", projectID: 1)
        let secondCompleted = VikunjaTask(id: 20, title: "Outline", isDone: true, projectID: 1)
        let secondOpen = VikunjaTask(id: 10, title: "Check", projectID: 1)

        let picker = RelationTaskPickerSheet(
            kind: .subtask,
            sourceTask: VikunjaTask(id: 1, title: "Plan", projectID: 1),
            results: [firstCompleted, firstOpen, secondCompleted, secondOpen],
            projectTitle: { _ in nil },
            onAppear: {},
            onSearch: { _ in },
            onSelect: { _ in },
        )

        #expect(picker.orderedResults == [firstOpen, secondOpen, firstCompleted, secondCompleted])
    }

    @Test
    func `picker identifies all existing links regardless of the selected kind`() {
        let localSubtask = TaskRelation(id: .local(UUID()), title: "Draft", projectID: 1)
        let review = TaskRelation(id: 2, title: "Review", projectID: 1)
        let publish = TaskRelation(id: 3, title: "Publish", projectID: 1)
        let source = VikunjaTask(
            id: 1, title: "Plan", projectID: 1,
            subtasks: [localSubtask], dependsOn: [review], blocks: [publish],
            otherRelations: [.related: [review]],
        )
        let unrelated = VikunjaTask(id: 4, title: "Unrelated", projectID: 1)
        let picker = RelationTaskPickerSheet(
            kind: .duplicates,
            sourceTask: source,
            results: [unrelated],
            projectTitle: { _ in nil },
            onAppear: {},
            onSearch: { _ in },
            onSelect: { _ in },
        )

        #expect(picker.linkedKindsByTaskID[localSubtask.id] == [.subtask])
        #expect(picker.linkedKindsByTaskID[review.id] == [.related, .blocked])
        #expect(picker.linkedKindsByTaskID[publish.id] == [.blocking])
        #expect(picker.linkedKindsByTaskID[unrelated.id] == nil)
    }

    @Test
    func `kind picker offers subtask only when the caller asks for it`() {
        let details = RelationKindPickerSheet { _ in }
        let taskMenu = RelationKindPickerSheet(includesSubtask: true) { _ in }

        #expect(!details.kinds.contains(.subtask))
        #expect(taskMenu.kinds == [.subtask] + details.kinds)
        #expect(!taskMenu.kinds.contains(.parenttask))
    }
}

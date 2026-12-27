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
            results: [firstCompleted, firstOpen, secondCompleted, secondOpen],
            projectTitle: { _ in nil },
            onAppear: {},
            onSearch: { _ in },
            onSelect: { _ in },
        )

        #expect(picker.orderedResults == [firstOpen, secondOpen, firstCompleted, secondCompleted])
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

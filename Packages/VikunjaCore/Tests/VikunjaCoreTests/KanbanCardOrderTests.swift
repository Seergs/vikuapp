import Foundation
import Testing
@testable import VikunjaCore

struct KanbanCardOrderTests {
    private func task(_ id: Int, title: String = "Task", priority: VikunjaTask.Priority = .unset) -> VikunjaTask {
        VikunjaTask(id: .remote(id), title: title, priority: priority, projectID: 1)
    }

    @Test
    func `manual order keeps the server order unchanged`() {
        let tasks = [task(3, priority: .low), task(1, priority: .urgent), task(2)]

        #expect(KanbanCardOrder.manual.arranged(tasks).map(\.id) == [3, 1, 2])
    }

    @Test
    func `sorted order applies the task sort within a column`() {
        let tasks = [task(1, priority: .low), task(2, priority: .doNow), task(3, priority: .medium)]
        let order = KanbanCardOrder.sorted(TaskSort(field: .priority, direction: .descending))

        #expect(order.arranged(tasks).map(\.id) == [2, 3, 1])
    }

    @Test
    func `choosing a field starts in its preferred direction`() {
        #expect(KanbanCardOrder.choosing(nil) == .manual)
        #expect(KanbanCardOrder.choosing(.priority) == .sorted(TaskSort(field: .priority, direction: .descending)))
        #expect(KanbanCardOrder.choosing(.dueDate) == .sorted(TaskSort(field: .dueDate, direction: .ascending)))
        #expect(KanbanCardOrder.choosing(.title) == .sorted(TaskSort(field: .title, direction: .ascending)))
    }

    @Test
    func `exposes the active sort only when sorted`() {
        let sort = TaskSort(field: .title, direction: .descending)

        #expect(KanbanCardOrder.manual.sort == nil)
        #expect(KanbanCardOrder.sorted(sort).sort == sort)
    }

    @Test(arguments: [KanbanCardOrder.manual, .sorted(TaskSort(field: .priority, direction: .descending))])
    func `round trips through coding`(order: KanbanCardOrder) throws {
        let data = try JSONEncoder().encode(order)

        #expect(try JSONDecoder().decode(KanbanCardOrder.self, from: data) == order)
    }
}

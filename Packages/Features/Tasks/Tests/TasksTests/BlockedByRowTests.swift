@testable import Tasks
import Testing
import VikunjaCore

struct BlockedByRowTests {
    private static func dependency(_ id: Int, isDone: Bool = false) -> TaskRelation {
        TaskRelation(id: .remote(id), title: "Task \(id)", isDone: isDone, projectID: 1)
    }

    @Test
    func `nothing to show without pending dependencies`() {
        #expect(BlockedByRow.Content(dependencies: []) == nil)
        #expect(BlockedByRow.Content(dependencies: [Self.dependency(1, isDone: true)]) == nil)
    }

    @Test
    func `a single pending dependency is named even when others are done`() {
        let pending = Self.dependency(2)
        #expect(BlockedByRow.Content(dependencies: [pending]) == .task(pending))
        #expect(BlockedByRow.Content(dependencies: [Self.dependency(1, isDone: true), pending]) == .task(pending))
    }

    @Test
    func `several pending dependencies are counted out of the total`() {
        let dependencies = [Self.dependency(1), Self.dependency(2, isDone: true), Self.dependency(3)]
        #expect(BlockedByRow.Content(dependencies: dependencies) == .count(pending: 2, total: 3))
    }
}

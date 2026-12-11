import Foundation
import Testing
import VikunjaCore
@testable import VikunjaPersistence

struct TaskEditableFieldsTests {
    @Test
    func `wire precision empty descriptions and reminder ordering do not create conflicts`() {
        let projectID = UUID()
        let first = TaskReminder(reminder: Date(timeIntervalSince1970: 1000.8))
        let second = TaskReminder(reminder: Date(timeIntervalSince1970: 2000.2))
        var task = VikunjaTask(
            id: 10, title: "Task", dueDate: Date(timeIntervalSince1970: 3000.5), projectID: 1,
            reminders: [first, second],
        )
        let base = TaskEditableFields(task, projectLocalID: projectID)
        task.description = ""
        task.dueDate = Date(timeIntervalSince1970: 3000)
        task.reminders = [
            TaskReminder(reminder: Date(timeIntervalSince1970: 2000)),
            TaskReminder(reminder: Date(timeIntervalSince1970: 1000)),
        ]
        #expect(base == TaskEditableFields(task, projectLocalID: projectID))
    }

    @Test
    func `relative reminder definitions are compared independently of their derived timestamp`() {
        let projectID = UUID()
        var task = VikunjaTask(
            id: 10, title: "Task", projectID: 1,
            reminders: [TaskReminder(
                reminder: Date(timeIntervalSince1970: 1000), relativePeriod: -60, relativeTo: .dueDate,
            )],
        )
        let base = TaskEditableFields(task, projectLocalID: projectID)
        task.reminders[0].reminder = Date(timeIntervalSince1970: 5000)
        #expect(base == TaskEditableFields(task, projectLocalID: projectID))
        task.reminders[0].relativePeriod = -120
        #expect(base != TaskEditableFields(task, projectLocalID: projectID))
    }

    private static func baseFields() -> TaskEditableFields {
        TaskEditableFields(VikunjaTask(id: 10, title: "Task", projectID: 1), projectLocalID: UUID())
    }

    @Test
    func `merge pushes the local edit as is while the server still matches the base`() {
        let base = Self.baseFields()
        var local = base
        local.priority = 3
        #expect(TaskEditMerge.merge(base: base, local: local, server: base) == .merged(serverFields: []))
    }

    @Test
    func `merge takes fields changed only on the server`() {
        let base = Self.baseFields()
        var local = base
        local.priority = 3
        var server = base
        server.title = "External edit"
        server.dueDate = Date(timeIntervalSince1970: 5000)
        #expect(
            TaskEditMerge.merge(base: base, local: local, server: server) == .merged(serverFields: [.title, .dueDate]),
        )
    }

    @Test
    func `merge reports only fields both sides changed to different values`() {
        let base = Self.baseFields()
        var local = base
        local.priority = 3
        local.title = "Local title"
        local.isDone = true
        var server = base
        server.priority = 4
        server.title = "Server title"
        server.isDone = true
        server.description = "Server description"
        #expect(TaskEditMerge.merge(base: base, local: local, server: server) == .conflict([.priority, .title]))
    }

    @Test
    func `merge treats a server that already holds the result as applied`() {
        let base = Self.baseFields()
        var local = base
        local.priority = 3
        #expect(TaskEditMerge.merge(base: base, local: local, server: local) == .alreadyApplied)
        var server = local
        server.title = "External edit"
        #expect(TaskEditMerge.merge(base: base, local: local, server: server) == .alreadyApplied)
        // An edit with no remaining local change has nothing to push either.
        #expect(TaskEditMerge.merge(base: base, local: base, server: server) == .alreadyApplied)
    }

    @Test
    func `merge reports a project conflict when the server task cannot be compared`() {
        let base = Self.baseFields()
        #expect(TaskEditMerge.merge(base: base, local: base, server: nil) == .conflict([.project]))
    }

    @Test
    func `legacy payloads decode without inventing a baseline`() throws {
        let json = """
        {"title":"Task","isDone":false,"priority":0,"projectLocalID":"00000000-0000-0000-0000-000000000001"}
        """
        let payload = try JSONDecoder().decode(TaskCreateOrUpdatePayload.self, from: Data(json.utf8))
        #expect(payload.baseFields == nil)
        #expect(payload.baseUpdatedAt == nil)
    }
}

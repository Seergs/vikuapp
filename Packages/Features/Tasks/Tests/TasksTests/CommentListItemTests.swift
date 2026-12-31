import Foundation
@testable import Tasks
import Testing
import VikunjaCore

struct CommentListItemTests {
    private func comment(_ id: EntityID, _ text: String, at seconds: TimeInterval) -> TaskComment {
        let date = Date(timeIntervalSince1970: seconds)
        return TaskComment(id: id, comment: text, author: User(id: 1, username: "me"), created: date, updated: date)
    }

    @Test func `rows match the thread when nothing is being edited`() {
        let comments = [comment(1, "One", at: 1), comment(2, "Two", at: 2)]
        let items = CommentListItem.items(for: comments, editing: nil, aliases: [:])
        #expect(items.map(\.id) == [1, 2])
        #expect(items.map(\.comment) == comments)
    }

    @Test func `an edited comment keeps its row when it receives its server id`() {
        let localID = EntityID.local(UUID())
        let edited = comment(localID, "Two", at: 2)
        let synced = [comment(1, "One", at: 1), comment(2, "Two", at: 2), comment(3, "Three", at: 3)]
        let items = CommentListItem.items(for: synced, editing: edited, aliases: [localID: 2])
        #expect(items.map(\.id) == [1, localID, 3])
        #expect(items.map(\.comment) == synced)
    }

    @Test(arguments: [0, 1, 2])
    func `an edited comment that a sync removed keeps its place`(index: Int) {
        var comments = [comment(1, "One", at: 1), comment(2, "Two", at: 2), comment(3, "Three", at: 3)]
        let expected = comments
        let edited = comments.remove(at: index)
        let items = CommentListItem.items(for: comments, editing: edited, aliases: [:])
        #expect(items.map(\.comment) == expected)
    }
}

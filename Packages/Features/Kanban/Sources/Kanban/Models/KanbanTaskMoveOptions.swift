import VikunjaCore

/// Captures the board and source represented by a card's context menu.
public struct KanbanTaskMoveOptions: Sendable {
    public struct Destination: Identifiable, Sendable {
        public let id: Int
        public let title: String
        public let isFull: Bool
    }

    public let taskID: EntityID
    public let viewID: Int
    public let sourceBucketID: Int
    public let destinations: [Destination]
}

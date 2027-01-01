/// What a link to another task shows in place of its URL.
public struct LinkedTask: Identifiable, Equatable, Hashable, Sendable {
    public let id: EntityID
    /// See `VikunjaTask.identifier`.
    public var identifier: String?
    public var title: String
    public var isDone: Bool
    public var projectID: EntityID

    public init(id: EntityID, identifier: String? = nil, title: String, isDone: Bool = false, projectID: EntityID) {
        self.id = id
        self.identifier = identifier
        self.title = title
        self.isDone = isDone
        self.projectID = projectID
    }
}

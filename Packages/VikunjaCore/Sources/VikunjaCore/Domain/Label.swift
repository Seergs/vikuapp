import Foundation

public struct Label: Identifiable, Equatable, Hashable, Sendable {
    public let id: EntityID
    public var title: String
    public var hexColor: String
    /// Not shown or cached. Read from the server so an update can send it
    /// back: the update endpoint clears a description it doesn't receive.
    public var description: String?

    public init(id: EntityID, title: String, hexColor: String, description: String? = nil) {
        self.id = id
        self.title = title
        self.hexColor = hexColor
        self.description = description
    }
}

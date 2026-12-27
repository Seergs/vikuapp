import Foundation
import VikunjaCore

/// The project fields a queued write carries. Used to replay only what the
/// person changed, so a project edit never reverts a server change to another
/// field.
struct ProjectEditableFields: Codable, Equatable, Sendable {
    var title: String
    var description: String?
    var isArchived: Bool
    var isFavorite: Bool
    /// `nil` for a top-level project, and also when the parent isn't cached
    /// (e.g. a project shared without its parent).
    var parentProjectLocalID: UUID?
    var position: Double
    var hexColor: String

    /// These fields with every change made between `base` and `edited`
    /// applied on top. A field both sides changed takes the edited value:
    /// project fields are visible and quick to correct, so the latest local
    /// choice wins instead of interrupting the person with a conflict.
    func applyingChanges(from base: Self, to edited: Self) -> Self {
        var result = self
        func apply(_ field: WritableKeyPath<Self, some Equatable>) {
            if edited[keyPath: field] != base[keyPath: field] {
                result[keyPath: field] = edited[keyPath: field]
            }
        }
        apply(\.title)
        apply(\.description)
        apply(\.isArchived)
        apply(\.isFavorite)
        apply(\.parentProjectLocalID)
        apply(\.position)
        apply(\.hexColor)
        return result
    }
}

extension ProjectEditableFields {
    init(_ project: Project, parentProjectLocalID: UUID?) {
        self.init(
            title: project.title, description: project.description, isArchived: project.isArchived,
            isFavorite: project.isFavorite, parentProjectLocalID: parentProjectLocalID,
            position: project.position, hexColor: project.hexColor,
        )
    }

    init(_ row: ProjectRecord) {
        self.init(
            title: row.title, description: row.description, isArchived: row.isArchived,
            isFavorite: row.isFavorite, parentProjectLocalID: row.parentProjectLocalID,
            position: row.position, hexColor: row.hexColor,
        )
    }

    init(_ payload: ProjectCreateOrUpdatePayload) {
        self.init(
            title: payload.title, description: payload.description, isArchived: payload.isArchived,
            isFavorite: payload.isFavorite, parentProjectLocalID: payload.parentProjectLocalID,
            position: payload.position, hexColor: payload.hexColor,
        )
    }

    func project(id: EntityID, parentProjectID: EntityID?) -> Project {
        Project(
            id: id, title: title, description: description, isArchived: isArchived,
            isFavorite: isFavorite, parentProjectID: parentProjectID, position: position, hexColor: hexColor,
        )
    }
}

extension ProjectRecord {
    mutating func apply(_ fields: ProjectEditableFields) {
        title = fields.title
        description = fields.description
        isArchived = fields.isArchived
        isFavorite = fields.isFavorite
        parentProjectLocalID = fields.parentProjectLocalID
        position = fields.position
        hexColor = fields.hexColor
    }
}

extension ProjectCreateOrUpdatePayload {
    init(_ fields: ProjectEditableFields, baseUpdatedAt: Date?, baseFields: ProjectEditableFields?) {
        self.init(
            title: fields.title, description: fields.description, isArchived: fields.isArchived,
            isFavorite: fields.isFavorite, parentProjectLocalID: fields.parentProjectLocalID,
            position: fields.position, hexColor: fields.hexColor,
            baseUpdatedAt: baseUpdatedAt, baseFields: baseFields,
        )
    }
}

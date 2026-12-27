import VikunjaCore

/// The label fields a queued write carries. Used to replay only what the
/// person changed, so renaming a label never reverts a color changed elsewhere.
struct LabelEditableFields: Codable, Equatable, Sendable {
    var title: String
    var hexColor: String

    /// These fields with every change made between `base` and `edited`
    /// applied on top. A field both sides changed takes the edited value,
    /// the same rule `ProjectEditableFields` follows.
    func applyingChanges(from base: Self, to edited: Self) -> Self {
        Self(
            title: edited.title == base.title ? title : edited.title,
            hexColor: edited.hexColor == base.hexColor ? hexColor : edited.hexColor,
        )
    }
}

extension LabelEditableFields {
    init(_ label: Label) {
        self.init(title: label.title, hexColor: label.hexColor)
    }

    init(_ row: LabelRecord) {
        self.init(title: row.title, hexColor: row.hexColor)
    }

    init(_ payload: LabelCreateOrUpdatePayload) {
        self.init(title: payload.title, hexColor: payload.hexColor)
    }

    func label(id: EntityID) -> Label {
        Label(id: id, title: title, hexColor: hexColor)
    }
}

extension LabelRecord {
    mutating func apply(_ fields: LabelEditableFields) {
        title = fields.title
        hexColor = fields.hexColor
    }
}

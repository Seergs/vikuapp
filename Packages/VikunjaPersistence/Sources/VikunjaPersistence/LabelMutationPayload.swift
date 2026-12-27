import Foundation

/// The frozen "what the user wants" snapshot a queued `create`/`update`
/// replays against the server — see `ProjectCreateOrUpdatePayload`'s doc
/// comment for why this is captured once rather than read live from
/// `LabelRecord` at drain time.
struct LabelCreateOrUpdatePayload: Codable, Equatable, Sendable {
    var title: String
    var hexColor: String
    /// The server's fields when the edit started, kept across later local
    /// edits and pulls. `nil` for a `create`, and in payloads queued before
    /// field merging, which push both fields.
    var baseFields: LabelEditableFields?
}

/// What a queued `delete` needs to address the row server-side, since the
/// local row may already be gone by drain time.
struct LabelDeletePayload: Codable, Equatable, Sendable {
    var remoteID: Int
}

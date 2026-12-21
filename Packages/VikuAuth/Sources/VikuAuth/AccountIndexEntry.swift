import Foundation
import VikunjaCore

/// One element of the stored account index. An element this build can't
/// decode (typically written by a newer build, for example with an auth
/// method this build doesn't know) is kept as raw JSON so it can be written
/// back unchanged instead of being lost.
enum AccountIndexEntry: Codable {
    case account(InstanceAccount)
    case unreadable(JSONValue)

    init(from decoder: Decoder) throws {
        if let account = try? InstanceAccount(from: decoder) {
            self = .account(account)
        } else {
            self = try .unreadable(JSONValue(from: decoder))
        }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case let .account(account):
            try account.encode(to: encoder)
        case let .unreadable(value):
            try value.encode(to: encoder)
        }
    }

    var account: InstanceAccount? {
        if case let .account(account) = self {
            account
        } else {
            nil
        }
    }

    /// The account id of an unreadable element, when it still has one, so
    /// its credential can travel with it during a keychain migration.
    var unreadableAccountID: UUID? {
        guard case let .unreadable(.object(fields)) = self,
              case let .string(id) = fields["id"] else { return nil }
        return UUID(uuidString: id)
    }
}

/// A JSON value that round-trips through `JSONDecoder`/`JSONEncoder` without
/// losing integer precision (stored dates are 64-bit bit patterns).
enum JSONValue: Codable, Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case uint(UInt64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .int(value)
        } else if let value = try? container.decode(UInt64.self) {
            self = .uint(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = try .object(container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .int(value): try container.encode(value)
        case let .uint(value): try container.encode(value)
        case let .double(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }
}

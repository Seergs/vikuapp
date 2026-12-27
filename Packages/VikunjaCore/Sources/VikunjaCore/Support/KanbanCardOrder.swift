import Foundation

/// How cards are arranged inside each Kanban column on this device.
///
/// Vikunja stores no sort on a view: its only card order is each task's
/// per-view position, set by dragging or by "Move to top/bottom". `manual`
/// shows that server order unchanged. `sorted` is a display preference only;
/// it never rewrites positions, so other clients keep the board as arranged.
public enum KanbanCardOrder: Sendable, Hashable, Codable {
    case manual
    case sorted(TaskSort)

    /// The sort in effect, or nil for the server's manual order.
    public var sort: TaskSort? {
        if case let .sorted(sort) = self {
            sort
        } else {
            nil
        }
    }

    /// One column's cards in display order. `tasks` must already be in server order.
    public func arranged(_ tasks: [VikunjaTask]) -> [VikunjaTask] {
        switch self {
        case .manual: tasks
        case let .sorted(sort): sort.sorted(tasks)
        }
    }

    /// The order to use after choosing `field` in a picker, where nil means manual.
    /// Each field starts in the direction people usually want first, so picking
    /// Priority puts the most important cards at the top.
    public static func choosing(_ field: TaskSort.Field?) -> KanbanCardOrder {
        guard let field else { return .manual }
        return .sorted(TaskSort(field: field, direction: field.preferredDirection))
    }
}

public extension TaskSort.Field {
    /// Earliest due date, highest priority and A to Z come first by default.
    var preferredDirection: TaskSort.Direction {
        switch self {
        case .dueDate, .title: .ascending
        case .priority: .descending
        }
    }
}

/// Reads and writes a Kanban board's card order on this device. Bound to one
/// account at composition; boards are identified by their Vikunja view ID.
@MainActor
public protocol KanbanCardOrderStoring {
    func cardOrder(forViewID viewID: Int) -> KanbanCardOrder
    func setCardOrder(_ order: KanbanCardOrder, forViewID viewID: Int)
}

import Foundation
import VikunjaCore

/// Stores each Kanban board's card order on this device, scoped to one signed-in account.
/// Never synced: Vikunja has no per-view sort, and the preference only changes how Viku draws cards.
struct KanbanCardOrderStore: KanbanCardOrderStoring {
    let defaults: UserDefaults
    let accountID: UUID

    func cardOrder(forViewID viewID: Int) -> KanbanCardOrder {
        guard let data = defaults.data(forKey: key(for: viewID)),
              let order = try? JSONDecoder().decode(KanbanCardOrder.self, from: data) else { return .manual }
        return order
    }

    func setCardOrder(_ order: KanbanCardOrder, forViewID viewID: Int) {
        guard order != .manual else {
            defaults.removeObject(forKey: key(for: viewID))
            return
        }
        guard let data = try? JSONEncoder().encode(order) else { return }
        defaults.set(data, forKey: key(for: viewID))
    }

    private func key(for viewID: Int) -> String {
        "kanbanCardOrder.\(accountID.uuidString).\(viewID)"
    }
}

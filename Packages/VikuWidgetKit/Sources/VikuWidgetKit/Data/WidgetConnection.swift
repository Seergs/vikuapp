import Foundation
import VikunjaCore

struct WidgetConnection {
    let account: InstanceAccount?
    let showsName: Bool

    static func resolve(_ selection: UUID?, in store: any AccountStoreProtocol) async throws -> Self? {
        if let selection {
            let accounts = try await store.fetchAccounts()
            guard let account = accounts.first(where: { $0.id == selection }) else { return nil }
            return Self(account: account, showsName: accounts.count > 1)
        }
        let account = try? await store.activeAccount()
        let accounts = try? await store.fetchAccounts()
        return Self(account: account, showsName: (accounts?.count ?? 0) > 1)
    }
}

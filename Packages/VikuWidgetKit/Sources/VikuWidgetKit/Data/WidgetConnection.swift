import Foundation
import VikunjaCore

struct WidgetConnection {
    let account: InstanceAccount?
    let showsName: Bool
    /// The saved connections were read and there are none. A failed read is
    /// not enough, because cached content should survive that.
    var isDisconnected = false

    static func resolve(_ selection: UUID?, in store: any AccountStoreProtocol) async throws -> Self? {
        if let selection {
            let accounts = try await store.fetchAccounts()
            guard let account = accounts.first(where: { $0.id == selection }) else { return nil }
            return Self(account: account, showsName: accounts.count > 1)
        }
        let account = try? await store.activeAccount()
        let accounts = try? await store.fetchAccounts()
        return Self(
            account: account,
            showsName: (accounts?.count ?? 0) > 1,
            isDisconnected: account == nil && accounts?.isEmpty == true,
        )
    }

    static func isAuthFailure(_ error: any Error) -> Bool {
        guard let error = error as? VikunjaError else { return false }
        return error == .unauthorized || error == .sessionExpired
    }
}

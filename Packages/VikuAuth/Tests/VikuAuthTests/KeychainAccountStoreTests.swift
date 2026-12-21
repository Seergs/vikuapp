import Foundation
import Testing
@testable import VikuAuth
import VikunjaCore

/// Exercises the real Keychain (generic password items), so this suite runs
/// serialized against a service namespace unique to the test process to avoid
/// clobbering state across parallel test runs.
@Suite(.serialized)
struct KeychainAccountStoreTests {
    private func makeStore() -> KeychainAccountStore {
        KeychainAccountStore(service: "dev.sergiosuarez.viku.tests.\(UUID().uuidString)")
    }

    private func makeAccount(displayName: String = "Home") -> InstanceAccount {
        InstanceAccount(displayName: displayName, baseURL: URL(string: "https://tasks.example.com")!, userID: 1)
    }

    @Test
    func `renewal cannot overwrite a replacement credential or revive a removed account`() async throws {
        let store = makeStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "old")
        #expect(try await store.updateSession(
            for: account, matchingToken: "old", token: "renewed", needsReauthentication: false,
        ))
        var verified = account
        verified.userID = 1
        try await store.replaceSession(verified, token: "new-login", expected: account, matchingToken: "renewed")
        #expect(try await !store.updateSession(
            for: account, matchingToken: "renewed", token: "late-result", needsReauthentication: false,
        ))
        #expect(try await !store.updateSession(
            for: account, matchingToken: "renewed", token: nil, needsReauthentication: true,
        ))
        #expect(try await store.token(forAccountID: account.id) == "new-login")
        #expect(try await store.activeAccount()?.needsReauthentication == false)
        try await store.removeAccount(id: account.id)
        #expect(try await !store.updateSession(
            for: account, matchingToken: "new-login", token: "late-result", needsReauthentication: false,
        ))
        #expect(try await store.fetchAccounts().isEmpty)
    }

    @Test
    func `falls back to the private keychain when the access group is unusable`() async throws {
        // A bogus access group the test process has no entitlement for: the
        // store must not fail every call, it must transparently fall back to
        // the app's private keychain.
        let service = "dev.sergiosuarez.viku.tests.\(UUID().uuidString)"
        let store = KeychainAccountStore(service: service, accessGroup: "bogus.unentitled.group")
        let account = makeAccount()

        try await store.addAccount(account, token: "secret-token")

        #expect(try await store.activeAccount() == account)
        #expect(try await store.token(forAccountID: account.id) == "secret-token")

        // And a store without any group sees the same items.
        let plain = KeychainAccountStore(service: service)
        #expect(try await plain.fetchAccounts() == [account])
    }

    @Test
    func `an index that is not readable at all reads as no accounts and is replaced by the next save`() async throws {
        let service = "dev.sergiosuarez.viku.tests.\(UUID().uuidString)"
        // Plain corruption: garbage where the account index JSON should be.
        try Keychain.save(Data("not valid json".utf8), service: service, account: "instance-accounts-index")
        let store = KeychainAccountStore(service: service)

        #expect(try await store.fetchAccounts().isEmpty)

        let account = makeAccount()
        try await store.addAccount(account, token: "secret-token")
        #expect(try await store.fetchAccounts() == [account])
    }

    @Test
    func `an account from a newer build is hidden but kept in the keychain`() async throws {
        let service = "dev.sergiosuarez.viku.tests.\(UUID().uuidString)"
        let store = KeychainAccountStore(service: service)
        let known = makeAccount()
        try await store.addAccount(known, token: "known-token")
        let future = try appendFutureAccount(service: service)
        try Keychain.save(Data("future-token".utf8), service: service, account: "instance-token-\(Self.futureID)")

        #expect(try await store.fetchAccounts() == [known])
        #expect(try await store.activeAccount() == known)
        #expect(try storedIndex(service: service).contains(future))
        #expect(try await store.token(forAccountID: Self.futureID) == "future-token")
    }

    @Test
    func `saving the index keeps accounts from a newer build untouched`() async throws {
        let service = "dev.sergiosuarez.viku.tests.\(UUID().uuidString)"
        let store = KeychainAccountStore(service: service)
        let known = makeAccount()
        try await store.addAccount(known, token: "known-token")
        let future = try appendFutureAccount(service: service)

        let added = makeAccount(displayName: "Work")
        try await store.addAccount(added, token: "work-token")
        var renamed = known
        renamed.displayName = "Renamed"
        try await store.updateAccount(renamed, token: nil)
        try await store.removeAccount(id: added.id)

        #expect(try await store.fetchAccounts() == [renamed])
        #expect(try storedIndex(service: service).contains(future))
    }

    @Test
    func `an index with only accounts from a newer build keeps them when a new account is added`() async throws {
        let service = "dev.sergiosuarez.viku.tests.\(UUID().uuidString)"
        let future = Self.futureAccountJSON()
        try Keychain.save(JSONEncoder().encode([future]), service: service, account: "instance-accounts-index")
        let store = KeychainAccountStore(service: service)

        #expect(try await store.fetchAccounts().isEmpty)

        let account = makeAccount()
        try await store.addAccount(account, token: "secret-token")
        #expect(try await store.fetchAccounts() == [account])
        #expect(try storedIndex(service: service).contains(future))
    }

    private static let futureID = UUID()

    /// An index element as a newer build might write it: an auth method this
    /// build doesn't know, plus a field it has never seen.
    private static func futureAccountJSON() -> JSONValue {
        .object([
            "id": .string(futureID.uuidString),
            "displayName": .string("Future"),
            "baseURL": .string("https://future.example.com"),
            "createdAt": .int(4_742_000_000_000_000_123),
            "authMethod": .string("passkey"),
            "userID": .int(3),
            "signInMethod": .string("passkey"),
        ])
    }

    private func storedIndex(service: String) throws -> [JSONValue] {
        let data = try #require(try Keychain.read(service: service, account: "instance-accounts-index"))
        return try JSONDecoder().decode([JSONValue].self, from: data)
    }

    private func appendFutureAccount(service: String) throws -> JSONValue {
        let future = Self.futureAccountJSON()
        let index = try storedIndex(service: service) + [future]
        try Keychain.save(JSONEncoder().encode(index), service: service, account: "instance-accounts-index")
        return future
    }

    @Test
    func `starts with no accounts`() async throws {
        let store = makeStore()

        #expect(try await store.fetchAccounts().isEmpty)
        #expect(try await store.activeAccount() == nil)
    }

    @Test
    func `adding an account persists it and its token and makes it active`() async throws {
        let store = makeStore()
        let account = makeAccount()

        try await store.addAccount(account, token: "secret-token")

        #expect(try await store.fetchAccounts() == [account])
        #expect(try await store.activeAccount() == account)
        #expect(try await store.token(forAccountID: account.id) == "secret-token")
    }

    @Test
    func `adding A second account makes it the active one without losing the first`() async throws {
        let store = makeStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")

        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")

        #expect(try await Set(store.fetchAccounts().map(\.id)) == Set([first.id, second.id]))
        #expect(try await store.activeAccount() == second)
        #expect(try await store.token(forAccountID: first.id) == "first-token")
    }

    @Test
    func `set active account switches the active pointer`() async throws {
        let store = makeStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")

        try await store.setActiveAccount(id: first.id)

        #expect(try await store.activeAccount() == first)
    }

    @Test
    func `set active account throws for an unknown ID`() async throws {
        let store = makeStore()

        await #expect(throws: VikunjaError.notFound) {
            try await store.setActiveAccount(id: UUID())
        }
    }

    @Test
    func `updating an account changes its metadata without touching the active pointer`() async throws {
        let store = makeStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")
        try await store.setActiveAccount(id: first.id)

        var renamed = second
        renamed.displayName = "Office"
        try await store.updateAccount(renamed, token: nil)

        #expect(try await store.fetchAccounts().contains(renamed))
        #expect(try await store.activeAccount() == first)
        #expect(try await store.token(forAccountID: second.id) == "second-token")
    }

    @Test
    func `updating an account with A token rotates the stored credential`() async throws {
        let store = makeStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "old-token")

        var verified = account
        verified.userID = 1
        try await store.replaceSession(verified, token: "new-token", expected: account, matchingToken: "old-token")

        #expect(try await store.token(forAccountID: account.id) == "new-token")
    }

    @Test
    func `updating an unknown account throws`() async throws {
        let store = makeStore()

        await #expect(throws: VikunjaError.notFound) {
            try await store.updateAccount(makeAccount(), token: nil)
        }
    }

    @Test
    func `removing the active account promotes another one`() async throws {
        let store = makeStore()
        let first = makeAccount(displayName: "Home")
        let second = makeAccount(displayName: "Work")
        try await store.addAccount(first, token: "first-token")
        try await store.addAccount(second, token: "second-token")

        try await store.removeAccount(id: second.id)

        #expect(try await store.fetchAccounts() == [first])
        #expect(try await store.activeAccount() == first)
        #expect(try await store.token(forAccountID: second.id) == nil)
    }

    @Test
    func `removing the last account leaves no active account`() async throws {
        let store = makeStore()
        let account = makeAccount()
        try await store.addAccount(account, token: "secret-token")

        try await store.removeAccount(id: account.id)

        #expect(try await store.fetchAccounts().isEmpty)
        #expect(try await store.activeAccount() == nil)
    }

    @Test
    func `established identity cannot change through metadata session or duplicate add`() async throws {
        let store = makeStore()
        let account = try InstanceAccount(
            displayName: "Home", baseURL: #require(URL(string: "https://tasks.example.com")), userID: 1, username: "sergio",
        )
        try await store.addAccount(account, token: "original")
        defer { Task { try? await store.removeAccount(id: account.id) } }
        var anotherServer = account
        anotherServer.baseURL = try #require(URL(string: "https://other.example.com"))
        await #expect(throws: ConnectionIdentityError.serverChanged) {
            try await store.updateAccount(anotherServer, token: nil)
        }
        var anotherUser = account
        anotherUser.userID = 2
        await #expect(throws: ConnectionIdentityError.userChanged) {
            try await store.replaceSession(
                anotherUser, token: "candidate", expected: account, matchingToken: "original",
            )
        }
        await #expect(throws: ConnectionIdentityError.sessionChanged) {
            try await store.addAccount(anotherServer, token: "candidate")
        }
        await #expect(throws: ConnectionIdentityError.sessionChanged) {
            try await store.updateAccount(account, token: "unverified")
        }
        #expect(try await store.activeAccount() == account)
        #expect(try await store.token(forAccountID: account.id) == "original")
    }

    @Test
    func `legacy binding trusts one identity and rejects later replacement and stale login`() async throws {
        let service = "dev.sergiosuarez.viku.tests.\(UUID().uuidString)"
        let store = KeychainAccountStore(service: service)
        let legacy = try InstanceAccount(displayName: "Legacy", baseURL: #require(URL(string: "https://tasks.example.com")))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.timeIntervalSinceReferenceDate.bitPattern)
        }
        try Keychain.save(encoder.encode([legacy]), service: service, account: "instance-accounts-index")
        try Keychain.save(Data("original".utf8), service: service, account: "instance-token-\(legacy.id.uuidString)")
        try await store.setActiveAccount(id: legacy.id)
        var bound = legacy
        bound.userID = 7
        bound.username = "first-user"
        try await store.replaceSession(bound, token: "accepted", expected: legacy, matchingToken: "original")
        await #expect(throws: ConnectionIdentityError.sessionChanged) {
            try await store.replaceSession(bound, token: "late", expected: legacy, matchingToken: "original")
        }
        var other = bound
        other.userID = 8
        await #expect(throws: ConnectionIdentityError.userChanged) {
            try await store.replaceSession(other, token: "other", expected: bound, matchingToken: "accepted")
        }
        #expect(try await store.activeAccount() == bound)
        #expect(try await store.token(forAccountID: bound.id) == "accepted")
        try await store.removeAccount(id: bound.id)
    }

    @Test
    func `a new unverified account cannot be persisted`() async throws {
        let store = makeStore()
        let unverified = try InstanceAccount(displayName: "New", baseURL: #require(URL(string: "https://tasks.example.com")))
        await #expect(throws: ConnectionIdentityError.unverifiedUser) {
            try await store.addAccount(unverified, token: "candidate")
        }
        #expect(try await store.fetchAccounts().isEmpty)
        #expect(try await store.token(forAccountID: unverified.id) == nil)
    }
}

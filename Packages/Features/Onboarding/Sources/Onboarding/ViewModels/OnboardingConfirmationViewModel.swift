import Foundation
import Observation
import VikunjaCore

@MainActor
@Observable
final class OnboardingConfirmationViewModel {
    enum Phase: Equatable {
        case syncing
        case ready(InitialSnapshotSummary)
        case pending
    }

    private let accountID: UUID
    private let provider: InitialSnapshotSummaryProviding
    private let accountStore: AccountStoreProtocol
    let host: String
    let name: String
    private(set) var phase: Phase = .syncing
    var connectionName: String
    private(set) var isSavingName = false
    private(set) var saveNameError: String?

    init(
        accountID: UUID, host: String, user: User,
        provider: InitialSnapshotSummaryProviding, accountStore: AccountStoreProtocol,
    ) {
        self.accountID = accountID
        self.provider = provider
        self.accountStore = accountStore
        self.connectionName = Self.suggestedConnectionName(for: host)
        self.host = host
        let name = user.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = name.flatMap { $0.isEmpty ? nil : $0 } ?? user.username
    }

    var canSaveName: Bool {
        !connectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSavingName
    }

    func saveConnectionName() async -> Bool {
        guard canSaveName else { return false }
        let name = connectionName.trimmingCharacters(in: .whitespacesAndNewlines)
        isSavingName = true
        saveNameError = nil
        defer { isSavingName = false }

        do {
            guard var account = try await accountStore.fetchAccounts().first(where: { $0.id == accountID }) else {
                throw VikunjaError.notFound
            }
            if account.displayName != name {
                account.displayName = name
                try await accountStore.updateAccount(account, token: nil)
            }
            return true
        } catch is CancellationError {
            return false
        } catch {
            saveNameError = String(localized: "Couldn’t save the connection name. Try again.", bundle: .module)
            return false
        }
    }

    static func suggestedConnectionName(for host: String) -> String {
        let labels = host.lowercased().split(separator: ".")
        let words = host.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let pairs = zip(words, words.dropFirst()).map { first, second in "\(first) \(second)" }
        let terms = Set(words.map(String.init) + pairs)
        if !terms.isDisjoint(with: ["homelab", "home lab"]) {
            return "Home Lab"
        }
        if !terms.isDisjoint(with: ["mainserver", "main server", "servidor principal"]) {
            return String(localized: "Main Server", bundle: .module)
        }
        if !terms.isDisjoint(with: ["tasks", "task", "tareas"]) {
            return String(localized: "Tasks", bundle: .module)
        }

        // Addresses and infrastructure labels make poor display names.
        if !host.contains(":"), let label = labels.first(where: { !["www", "api", "localhost"].contains($0) }),
           label.contains(where: \.isLetter) {
            return label.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .map(\.capitalized)
                .joined(separator: " ")
        }
        return "Vikunja"
    }

    @discardableResult
    func start() -> Task<Void, Never> {
        // The account may continue syncing after the person starts using the app.
        Task { [weak self, accountID, provider] in
            do {
                let summary = try await provider.prepareInitialSummary(accountID: accountID)
                self?.phase = .ready(summary)
            } catch {
                self?.phase = .pending
            }
        }
    }
}

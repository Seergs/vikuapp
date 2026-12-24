import Foundation
@testable import Onboarding
import Testing
import VikunjaCore

@MainActor
struct OnboardingConfirmationViewModelTests {
    @Test func `confirmation shows the verified name and waits for the saved account's summary`() async {
        let accountID = UUID()
        let summary = InitialSnapshotSummary(projectCount: 3, taskCount: 8)
        let provider = SummaryProvider(result: .success(summary))
        let model = OnboardingConfirmationViewModel(
            accountID: accountID, host: "tasks.example.com",
            user: User(id: 1, username: "alex", name: " Alex Rivera "),
            provider: provider, accountStore: FakeAccountStore(),
        )
        #expect(model.name == "Alex Rivera")
        #expect(model.phase == .syncing)

        await model.start().value

        #expect(await provider.requestedAccount == accountID)
        #expect(model.phase == .ready(summary))
    }

    @Test func `offline confirmation uses the username and leaves counts pending`() async {
        let model = OnboardingConfirmationViewModel(
            accountID: UUID(), host: "tasks.example.com",
            user: User(id: 1, username: "alex", name: " "),
            provider: SummaryProvider(result: .failure(.offline)), accountStore: FakeAccountStore(),
        )

        await model.start().value

        #expect(model.name == "alex")
        #expect(model.phase == .pending)
    }

    @Test func `leaving confirmation does not cancel the first sync`() async throws {
        let accountID = UUID()
        let provider = SummaryProvider(result: .success(InitialSnapshotSummary(projectCount: 1, taskCount: 2)))
        var model: OnboardingConfirmationViewModel? = OnboardingConfirmationViewModel(
            accountID: accountID, host: "tasks.example.com", user: User(id: 1, username: "alex"),
            provider: provider, accountStore: FakeAccountStore(),
        )
        weak var discardedModel = model
        let work = try #require(model).start()
        model = nil

        await work.value

        #expect(discardedModel == nil)
        #expect(await provider.requestedAccount == accountID)
    }

    @Test(arguments: [
        ("home-lab.example.com", "Home Lab"),
        ("vikunja.homelab.local", "Home Lab"),
        ("tasks.example.com", "Tasks"),
        ("main-server.example.com", "Main Server"),
        ("servidor-principal.example.com", "Main Server"),
        ("www.team-space.example.com", "Team Space"),
        ("192.168.0.10", "Vikunja"),
        ("::1", "Vikunja"),
    ])
    func `suggests a readable connection name from the host`(host: String, expectedName: String) {
        #expect(OnboardingConfirmationViewModel.suggestedConnectionName(for: host) == expectedName)
    }

    @Test func `a nonblank name renames the saved account without changing its credentials`() async throws {
        let store = FakeAccountStore()
        let account = try InstanceAccount(
            displayName: "tasks.example.com",
            baseURL: #require(URL(string: "https://tasks.example.com")),
            userID: 1,
        )
        try await store.addAccount(account, token: "fixture")
        let model = OnboardingConfirmationViewModel(
            accountID: account.id, host: "tasks.example.com", user: User(id: 1, username: "alex"),
            provider: SummaryProvider(result: .failure(.offline)), accountStore: store,
        )

        #expect(model.connectionName == "Tasks")
        model.connectionName = "  "
        #expect(!model.canSaveName)
        #expect(await !model.saveConnectionName())
        #expect(store.accounts.first?.displayName == account.displayName)

        model.connectionName = "  Trabajo  "
        #expect(await model.saveConnectionName())
        #expect(store.accounts.first?.displayName == "Trabajo")
        #expect(store.tokens[account.id] == "fixture")
    }

    @Test func `failure to save the name keeps the edit available for retry`() async {
        let model = OnboardingConfirmationViewModel(
            accountID: UUID(), host: "tasks.example.com", user: User(id: 1, username: "alex"),
            provider: SummaryProvider(result: .failure(.offline)), accountStore: FakeAccountStore(),
        )

        model.connectionName = "Trabajo"
        #expect(await !model.saveConnectionName())
        #expect(model.saveNameError != nil)
        #expect(model.canSaveName)
        #expect(model.connectionName == "Trabajo")
    }

    private actor SummaryProvider: InitialSnapshotSummaryProviding {
        let result: Result<InitialSnapshotSummary, VikunjaError>
        private(set) var requestedAccount: UUID?

        init(result: Result<InitialSnapshotSummary, VikunjaError>) {
            self.result = result
        }

        func prepareInitialSummary(accountID: UUID) async throws -> InitialSnapshotSummary {
            requestedAccount = accountID
            return try result.get()
        }
    }
}

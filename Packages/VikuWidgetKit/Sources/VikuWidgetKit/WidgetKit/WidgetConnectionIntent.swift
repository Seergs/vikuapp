#if canImport(WidgetKit)
import AppIntents
import Foundation
import VikunjaCore

struct WidgetConnectionIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Connection"

    /// Leave this unset until the user picks a connection. WidgetKit can
    /// reuse a gallery default after the active account changes.
    @Parameter(title: "Connection")
    var connection: WidgetConnectionEntity?

    static var parameterSummary: some ParameterSummary {
        Summary { \.$connection }
    }
}

struct WidgetConnectionEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Connection")
    static let defaultQuery = WidgetConnectionQuery()

    let id: UUID
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    init(account: InstanceAccount) {
        self.id = account.id
        self.name = account.displayName
    }

    init(unavailableID: UUID) {
        self.id = unavailableID
        self.name = String(localized: "Connection removed", bundle: .module)
    }
}

struct WidgetConnectionQuery: EntityQuery {
    func suggestedEntities() async throws -> [WidgetConnectionEntity] {
        try await VikuWidgetEnvironment.makeAccountStore().fetchAccounts()
            .map(WidgetConnectionEntity.init(account:))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func entities(for identifiers: [UUID]) async throws -> [WidgetConnectionEntity] {
        let accounts = try? await VikuWidgetEnvironment.makeAccountStore().fetchAccounts()
        let accountsByID = Dictionary(uniqueKeysWithValues: (accounts ?? []).map { ($0.id, $0) })
        // Preserve the saved ID so a removed connection never becomes an unconfigured widget.
        return identifiers.map {
            accountsByID[$0].map(WidgetConnectionEntity.init(account:))
                ?? WidgetConnectionEntity(unavailableID: $0)
        }
    }
}
#endif

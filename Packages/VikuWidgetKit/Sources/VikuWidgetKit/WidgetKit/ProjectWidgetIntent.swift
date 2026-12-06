#if os(iOS)
import AppIntents
import Foundation

struct ProjectWidgetIntent: WidgetConfigurationIntent {
    /// WidgetKit reads intent metadata from the extension's main bundle.
    static let title: LocalizedStringResource = "Project"

    @Parameter(title: "Project")
    var project: ProjectWidgetEntity?

    static var parameterSummary: some ParameterSummary {
        Summary { \.$project }
    }
}

struct ProjectWidgetEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Project")
    static let defaultQuery = ProjectWidgetQuery()

    let id: String
    let name: String
    let accountName: String?

    var displayRepresentation: DisplayRepresentation {
        if let accountName {
            DisplayRepresentation(title: "\(name)", subtitle: "\(accountName)")
        } else {
            DisplayRepresentation(title: "\(name)")
        }
    }

    init(choice: ProjectWidgetChoice) {
        self.id = choice.selection.id
        self.name = choice.projectName
        self.accountName = choice.accountName
    }

    init(unavailableID: String) {
        self.id = unavailableID
        self.name = String(localized: "Project unavailable", bundle: .module)
        self.accountName = nil
    }
}

struct ProjectWidgetQuery: EntityStringQuery {
    func suggestedEntities() async throws -> [ProjectWidgetEntity] {
        try await VikuWidgetEnvironment.makeProjectSnapshotLoader().choices().map(ProjectWidgetEntity.init(choice:))
    }

    func entities(matching string: String) async throws -> [ProjectWidgetEntity] {
        try await suggestedEntities().filter {
            $0.name.localizedStandardContains(string) || $0.accountName?.localizedStandardContains(string) == true
        }
    }

    func entities(for identifiers: [String]) async throws -> [ProjectWidgetEntity] {
        let selections = identifiers.compactMap(ProjectWidgetSelection.init(id:))
        let choices = try? await VikuWidgetEnvironment.makeProjectSnapshotLoader()
            .choices(accountIDs: Set(selections.map(\.accountID)))
        let byID = Dictionary(uniqueKeysWithValues: (choices ?? []).map { ($0.selection.id, $0) })
        // Keep the saved selection resolvable when its project disappears or
        // the cache is temporarily inaccessible. The timeline renders the cause.
        return selections.map { selection in
            byID[selection.id].map(ProjectWidgetEntity.init(choice:))
                ?? ProjectWidgetEntity(unavailableID: selection.id)
        }
    }
}
#endif

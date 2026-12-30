#if DEBUG
import Foundation
import VikunjaCore

nonisolated enum UITestScenario: String, Codable {
    case smoke
    case unauthenticated
    case cached
    case empty
    case todayFavorites
    case multiAccount
    case capabilityLimited
    case descriptionEditor
    case longDescriptionEditor
    case delayedDescriptionImage
    case oidcOnly
    case oauthServer
    case expiredConnection

    var instances: [InstanceAccount] {
        var primary = Self.account(number: 1, name: "UI Test Account", host: "ui-testing.invalid")
        if self == .multiAccount {
            return [primary, Self.account(number: 2, name: "UI Test Second Account", host: "second.ui-testing.invalid")]
        }
        if self == .expiredConnection {
            primary.authMethod = .password
            primary.userID = 1
            primary.username = "uitester"
            primary.needsReauthentication = true
        }
        return [primary]
    }

    var version: String {
        self == .capabilityLimited ? "0.24.6" : "2.4.0"
    }

    private static func account(number: UInt8, name: String, host: String) -> InstanceAccount {
        guard let url = URL(string: "https://\(host)") else { fatalError("Invalid UI testing instance URL") }
        return InstanceAccount(
            id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, number)),
            displayName: name,
            baseURL: url,
            createdAt: Date(timeIntervalSince1970: 0),
        )
    }
}

/// Catalog entries shared by the fake server's repositories.
nonisolated enum UITestFixtures {
    static let attachmentPNG = """
    iVBORw0KGgoAAAANSUhEUgAAAEAAAAAoCAIAAADBrGu+AAAAWUlEQVR4nO3PUQkAIBTAwJfJpgawqyH8OITBAtxm
    7fN1wwUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWPHYBFn3AxMq4
    L64AAAAASUVORK5CYII=
    """
    /// A portrait PNG without dimensions in the task description.
    static let portraitAttachmentPNG = """
    iVBORw0KGgoAAAANSUhEUgAAAV4AAAKUAQAAAABky234AAAAcElEQVR4nO3KMQEAAAwCIPuX1gy7BzfpQWRZlmVZlm
    VZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZlmVZ
    lmVZlmVZlmVZlmX5Xx42BQUwBgxqpQAAAABJRU5ErkJggg==
    """

    static let imageDescription = """
    <p>Text with attachments</p>
    <img src="#" data-src="/api/v1/tasks/2/attachments/7" alt="Fixture attachment">
    <img src="#" data-src="/api/v1/tasks/2/attachments/8" alt="Offline attachment">
    """

    static let navigationLabel = Label(id: 1, title: "UI Test Navigation", hexColor: "4986A2")
    static let favoritesProject = Project(id: -1, title: "Favorites")
    static let favoriteTaskIDs: Set<Int> = [1, 2, 3, 4, 5]
    static let savedFilterProject = Project(id: -2, title: "UI Test Saved Filter")

    static func tasks(secondInstance: Bool, scenario: UITestScenario) -> [VikunjaTask] {
        let presentation = UITestPresentation.current
        let calendar = presentation?.calendar ?? .current
        let now = presentation?.referenceDate ?? Date()
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now) ?? now
        if secondInstance {
            return [VikunjaTask(id: 1, title: "UI Test: Second account task", dueDate: noon, projectID: 1)]
        }
        if scenario == .todayFavorites {
            return [
                VikunjaTask(id: 1, title: "UI Test: Plan today", dueDate: noon, projectID: 1),
                VikunjaTask(
                    id: 2, title: "UI Test: Review overdue",
                    dueDate: calendar.date(byAdding: .day, value: -1, to: noon), projectID: 1,
                ),
                VikunjaTask(id: 3, title: "UI Test: Undated favorite", projectID: 1),
                VikunjaTask(id: 4, title: "UI Test: Another favorite", projectID: 1),
                VikunjaTask(id: 5, title: "UI Test: Completed favorite", isDone: true, projectID: 1),
            ]
        }
        let agenda = """
        <ul data-type="taskList">
          <li data-type="taskItem" data-task-id="agenda-draft" data-checked="true"><p>Draft agenda</p></li>
          <li data-type="taskItem" data-task-id="agenda-send" data-checked="false"><p>Send agenda</p></li>
        </ul>
        """
        let imageOnly = #"<p><img src="/api/v2/tasks/2/attachments/1" alt="Test image"></p>"#
        let overdueDescription: String
        switch scenario {
        case .descriptionEditor:
            overdueDescription = imageDescription
        case .delayedDescriptionImage:
            overdueDescription = """
            <p>Text with a delayed attachment</p>
            <img src="#" data-src="/api/v1/tasks/2/attachments/9" alt="Portrait attachment">
            <p>Text below the image</p>
            \((1 ... 20).map { "<p>Paragraph \($0) after the image.</p>" }.joined())
            """
        case .longDescriptionEditor:
            let paragraphs = (1 ... 40).map { "<p>Paragraph \($0) in a long description.</p>" }.joined()
            overdueDescription = """
            <p>Start of the description</p>\(paragraphs)
            <table><tr><td><p>Last table cell</p></td></tr></table>
            <p>End of the description</p>
            """
        default:
            overdueDescription = imageOnly
        }
        return [
            VikunjaTask(
                id: 1, title: "UI Test: Plan today",
                description: scenario == .descriptionEditor ? nil : agenda,
                dueDate: noon, priority: .high, projectID: 1,
                labels: [navigationLabel],
            ),
            VikunjaTask(
                id: 2, title: "UI Test: Review overdue",
                description: overdueDescription,
                dueDate: calendar.date(byAdding: .day, value: -1, to: noon), projectID: 1,
            ),
        ]
    }
}
#endif

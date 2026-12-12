#if DEBUG
import Foundation
import VikunjaCore

nonisolated enum UITestScenario: String, Codable {
    case smoke
    case unauthenticated
    case cached
    case empty
    case multiAccount
    case capabilityLimited
    case descriptionEditor

    var instances: [InstanceAccount] {
        let primary = Self.account(number: 1, name: "UI Test Account", host: "ui-testing.invalid")
        if self == .multiAccount {
            return [primary, Self.account(number: 2, name: "UI Test Second Account", host: "second.ui-testing.invalid")]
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
    static let imageDescription = """
    <p>Text with attachments</p>
    <img src="#" data-src="/api/v1/tasks/2/attachments/7" alt="Fixture attachment">
    <img src="#" data-src="/api/v1/tasks/2/attachments/8" alt="Offline attachment">
    """

    static let navigationLabel = Label(id: 1, title: "UI Test Navigation", hexColor: "4986A2")
    static let savedFilterProject = Project(id: -2, title: "UI Test Saved Filter")

    static func tasks(secondInstance: Bool, scenario: UITestScenario) -> [VikunjaTask] {
        let presentation = UITestPresentation.current
        let calendar = presentation?.calendar ?? .current
        let now = presentation?.referenceDate ?? Date()
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now) ?? now
        if secondInstance {
            return [VikunjaTask(id: 1, title: "UI Test: Second account task", dueDate: noon, projectID: 1)]
        }
        let agenda = """
        <ul data-type="taskList">
          <li data-checked="true"><p>Draft agenda</p></li>
          <li data-checked="false"><p>Send agenda</p></li>
        </ul>
        """
        let imageOnly = #"<p><img src="/api/v2/tasks/2/attachments/1" alt="Test image"></p>"#
        return [
            VikunjaTask(
                id: 1, title: "UI Test: Plan today",
                description: scenario == .descriptionEditor ? nil : agenda,
                dueDate: noon, priority: .high, projectID: 1,
                labels: [navigationLabel],
            ),
            VikunjaTask(
                id: 2, title: "UI Test: Review overdue",
                description: scenario == .descriptionEditor ? imageDescription : imageOnly,
                dueDate: calendar.date(byAdding: .day, value: -1, to: noon), projectID: 1,
            ),
        ]
    }
}
#endif

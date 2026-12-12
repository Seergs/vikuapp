import Foundation
import VikuNavigation
import VikuWidgetKit

extension DeepLink {
    /// Parses a `viku://` URL the app was opened with. `nil` for anything
    /// that isn't a recognized route. `DeepLink` itself lives in
    /// `VikuNavigation` (so `VikuWidgetKit`'s App Intents can build one);
    /// only this URL bridge needs the `viku` scheme string.
    init?(url: URL) {
        guard url.scheme?.lowercased() == VikuWidgetConfig.urlScheme else { return nil }
        // A custom-scheme URL puts its first segment in `host`
        // (`viku://quick-add` → host "quick-add", not a path component).
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let project = components?.queryItems?.first { $0.name == "project" }?.value
        let projectID = project.flatMap(Int.init)
        let accountItem = components?.queryItems?.first { $0.name == "account" }
        let accountID = accountItem?.value.flatMap(UUID.init(uuidString:))
        if accountItem != nil, accountID == nil {
            return nil
        }

        switch components?.host {
        case "today":
            self = .taskWidget(destination: .today, accountID: accountID)
        case "calendar":
            self = .taskWidget(destination: .calendar, accountID: accountID)
        case "quick-add" where project == nil && accountID != nil:
            self = .taskWidget(destination: .quickAdd, accountID: accountID)
        case "quick-add" where accountItem == nil:
            self = .quickAdd(projectID: projectID)
        case "project", "quick-add":
            guard let projectID, projectID > 0, let accountID else { return nil }
            self = .projectWidget(id: projectID, accountID: accountID, addTask: components?.host == "quick-add")
        default:
            return nil
        }
    }
}

import Foundation

/// The server's trash, available in v2 only.
extension VikunjaEndpoints {
    static func trashedTasks(page: Int) -> Endpoint {
        Endpoint(path: "/api/v2/tasks/deleted", queryItems: [URLQueryItem(name: "page", value: String(page))])
    }

    static func trashedProjects(page: Int) -> Endpoint {
        Endpoint(path: "/api/v2/projects/deleted", queryItems: [URLQueryItem(name: "page", value: String(page))])
    }

    static func restoreTask(id: Int) -> Endpoint {
        Endpoint(path: "/api/v2/tasks/\(id)/restore", method: .post)
            .succeeding(on: .taskNotInTrash)
            .failing(with: .parentProjectInTrash, on: .projectInTrash)
    }

    static func restoreProject(id: Int) -> Endpoint {
        Endpoint(path: "/api/v2/projects/\(id)/restore", method: .post)
            .failing(with: .parentProjectInTrash, on: .parentProjectInTrash)
    }

    /// Succeeds for any valid token, whatever it has access to.
    static func testToken() -> Endpoint {
        Endpoint(path: "/api/v2/token/test")
    }
}

import Foundation

/// The server's trash, available in v2 only.
extension VikunjaEndpoints {
    static func trashedTasks(page: Int) -> Endpoint {
        Endpoint(path: "/api/v2/tasks/deleted", queryItems: [URLQueryItem(name: "page", value: String(page))])
    }

    static func trashedProjects(page: Int) -> Endpoint {
        Endpoint(path: "/api/v2/projects/deleted", queryItems: [URLQueryItem(name: "page", value: String(page))])
    }
}

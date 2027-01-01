import Foundation

/// Recognizes and writes links to a task in an instance's web app, such as
/// `https://tasks.example.com/tasks/123`. Follows the web app's own rules, so
/// both show the same links as tasks.
public struct TaskLinkParser: Equatable, Sendable {
    private let bases: [URLComponents]

    /// - Parameter baseURLs: every address the instance's web app is known
    ///   by. One with a path only matches links below that path.
    public init(baseURLs: [URL]) {
        self.bases = baseURLs.compactMap { URLComponents(url: $0, resolvingAgainstBaseURL: true) }
    }

    /// The linked task's server id, or `nil` when `href` leads anywhere else.
    public func taskID(in href: String) -> Int? {
        guard let link = Self.components(of: href), let path = Self.taskPath(of: link) else { return nil }
        let isKnown = bases.contains { base in
            Self.hasSameOrigin(link, base) && path.base == Self.directory(base.path)
        }
        return isKnown ? path.id : nil
    }

    /// Whether `href` has the shape of a task link on any server.
    public static func looksLikeTaskLink(_ href: String) -> Bool {
        components(of: href).flatMap(taskPath) != nil
    }

    /// The address of a task in the web app at `baseURL`, which `taskID(in:)`
    /// recognizes. `nil` when `baseURL` isn't a web address.
    public static func link(toTaskID id: Int, on baseURL: URL) -> String? {
        guard id > 0, var link = components(of: baseURL.absoluteString), link.host?.isEmpty == false else { return nil }
        link.user = nil
        link.password = nil
        link.query = nil
        link.fragment = nil
        link.path = directory(link.path) + "tasks/\(id)"
        return link.string
    }

    private static func components(of href: String) -> URLComponents? {
        guard let components = URLComponents(string: href.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(components.scheme?.lowercased())
        else { return nil }
        return components
    }

    /// Splits `/base/tasks/123` into `/base/` and `123`.
    private static func taskPath(of link: URLComponents) -> (base: String, id: Int)? {
        guard let marker = link.path.range(of: "/tasks/", options: .backwards) else { return nil }
        let digits = link.path[marker.upperBound...]
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }), let id = Int(digits), id > 0 else { return nil }
        return (directory(String(link.path[..<marker.lowerBound])), id)
    }

    private static func directory(_ path: String) -> String {
        path.hasSuffix("/") ? path : path + "/"
    }

    private static func hasSameOrigin(_ lhs: URLComponents, _ rhs: URLComponents) -> Bool {
        lhs.scheme?.lowercased() == rhs.scheme?.lowercased()
            && lhs.host?.lowercased() == rhs.host?.lowercased()
            && port(of: lhs) == port(of: rhs)
    }

    private static func port(of components: URLComponents) -> Int {
        components.port ?? (components.scheme?.lowercased() == "http" ? 80 : 443)
    }
}

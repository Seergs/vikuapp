import Foundation

/// The address of an instance's web app, which task links are written with. It
/// can differ from the address the account connects to.
@MainActor
public protocol FrontendURLProviding {
    /// The last address the server reported, available offline.
    var cachedFrontendURL: URL? { get }
    /// Asks the server again and returns the best known address.
    func refreshFrontendURL() async -> URL?
}

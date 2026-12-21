import Foundation

/// Everything an `OAuthLoginCoordinator` needs apart from the instance
/// itself: how this app identifies itself and where the sign-in page sends
/// the person back. Supplied once by the composition root, so the connection
/// forms can start the sign-in for whichever address the person types.
public struct OAuthClientConfiguration: Sendable {
    public let authorizer: OAuthAuthorizing
    public let clientID: String
    public let redirectURI: URL

    public init(authorizer: OAuthAuthorizing, clientID: String, redirectURI: URL) {
        self.authorizer = authorizer
        self.clientID = clientID
        self.redirectURI = redirectURI
    }

    /// The sign-in for the instance at `baseURL`, talking to it through
    /// `clientFactory`.
    public func makeCoordinator(
        baseURL: URL,
        clientFactory: InstanceClientFactoryProtocol,
    ) -> OAuthLoginCoordinator {
        OAuthLoginCoordinator(
            baseURL: baseURL,
            authService: clientFactory.makeAuthService(baseURL: baseURL),
            capabilityProvider: clientFactory.makeCapabilityProvider(baseURL: baseURL),
            authorizer: authorizer,
            clientID: clientID,
            redirectURI: redirectURI,
        )
    }
}

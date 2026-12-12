import Foundation

func widgetConnectionURL(destination: String, accountID: String?) -> URL? {
    var components = URLComponents()
    components.scheme = VikuWidgetConfig.urlScheme
    components.host = destination
    if let accountID, UUID(uuidString: accountID) != nil {
        components.queryItems = [URLQueryItem(name: "account", value: accountID)]
    }
    return components.url
}

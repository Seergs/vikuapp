import Foundation

/// What the address field keeps from typed or pasted text. The protocol has
/// its own selector, so a protocol in the text moves there.
struct OnboardingServerAddress: Equatable {
    let address: String
    /// `nil` when the text names no protocol, which keeps the selected one.
    let usesHTTP: Bool?

    init(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let prefix = trimmed.range(of: #"^https?://"#, options: [.regularExpression, .caseInsensitive]) else {
            self.address = text
            self.usesHTTP = nil
            return
        }
        self.address = String(trimmed[prefix.upperBound...])
        self.usesHTTP = trimmed[prefix].lowercased() == "http://"
    }
}

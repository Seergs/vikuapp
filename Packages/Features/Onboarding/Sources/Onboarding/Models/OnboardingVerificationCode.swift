enum OnboardingVerificationCode {
    static let length = 6

    /// Clipboard text can contain whitespace or hyphens between digit groups.
    static func fromPaste(_ text: String) -> String? {
        let characters = text.filter { !$0.isWhitespace && $0 != "-" }
        let digits = characters.compactMap(\.wholeNumberValue).filter { (0 ... 9).contains($0) }
        guard characters.count == length, digits.count == length else { return nil }
        return digits.map(String.init).joined()
    }
}

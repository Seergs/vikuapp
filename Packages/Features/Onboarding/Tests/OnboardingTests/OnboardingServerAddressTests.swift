@testable import Onboarding
import Testing

struct OnboardingServerAddressTests {
    @Test(arguments: [
        ("http://192.168.1.10:3456", "192.168.1.10:3456", true),
        (" HTTP://tasks.local/vikunja\n", "tasks.local/vikunja", true),
        ("https://tasks.example.com", "tasks.example.com", false),
    ])
    func `a pasted protocol moves to the selector`(text: String, address: String, usesHTTP: Bool) {
        let parsed = OnboardingServerAddress(text)
        #expect(parsed.address == address)
        #expect(parsed.usesHTTP == usesHTTP)
    }

    @Test(arguments: ["tasks.example.com", "http", "ftp://tasks.example.com", ""])
    func `text without a web protocol keeps the selected one`(text: String) {
        let parsed = OnboardingServerAddress(text)
        #expect(parsed.address == text)
        #expect(parsed.usesHTTP == nil)
    }
}

@testable import Onboarding
import Testing

struct OnboardingVerificationCodeTests {
    @Test(arguments: ["012345", " 012 345\n", "012-345", "٠١٢٣٤٥"])
    func `pasted codes keep all six digits including leading zeroes`(value: String) {
        #expect(OnboardingVerificationCode.fromPaste(value) == "012345")
    }

    @Test(arguments: ["", "12345", "1234567", "Invoice 123456", "123456 789012"])
    func `unrelated clipboard text does not become a code`(value: String) {
        #expect(OnboardingVerificationCode.fromPaste(value) == nil)
    }
}

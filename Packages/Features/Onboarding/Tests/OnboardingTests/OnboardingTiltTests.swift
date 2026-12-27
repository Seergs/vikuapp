import Foundation
@testable import Onboarding
import Testing

@MainActor
struct OnboardingTiltTests {
    @Test func `however the phone is held when the screen opens is the resting position`() {
        let tilt = OnboardingTilt()
        tilt.follow(CGVector(dx: 0.4, dy: 0.8))
        #expect(tilt.offset(depth: 1) == .zero)
    }

    @Test func `tilting moves nearer cards more and holding still brings them back`() {
        let tilt = OnboardingTilt()
        tilt.follow(.zero)
        for _ in 0 ..< 10 {
            tilt.follow(CGVector(dx: 0.3, dy: 0))
        }
        let near = tilt.offset(depth: 1).width
        #expect(near > tilt.offset(depth: 0.5).width)
        #expect(tilt.offset(depth: 0.5).width > 0)

        for _ in 0 ..< 600 {
            tilt.follow(CGVector(dx: 0.3, dy: 0))
        }
        #expect(tilt.offset(depth: 1).width < 0.1)
    }
}

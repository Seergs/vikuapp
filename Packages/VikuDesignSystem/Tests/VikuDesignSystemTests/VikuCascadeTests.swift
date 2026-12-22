import Testing
@testable import VikuDesignSystem

struct VikuCascadeTests {
    @Test func `a regular launch has no cascade`() {
        var cascade = VikuCascade()
        cascade.update(for: .complete)
        #expect(cascade.stage == .finished)
    }

    @Test func `content that loads after the arrival still cascades`() {
        var cascade = VikuCascade()
        cascade.update(for: .waiting)
        #expect(cascade.stage == .waiting)
        cascade.update(for: .content)
        cascade.update(for: .complete)
        #expect(cascade.stage == .running)
        cascade.finish()
        #expect(cascade.stage == .finished)
    }

    @Test func `a skipped arrival never leaves content hidden`() {
        var cascade = VikuCascade()
        cascade.update(for: .waiting)
        cascade.update(for: .complete)
        #expect(cascade.stage == .finished)
    }

    @Test func `elements below the fold do not add delay`() {
        #expect(VikuCascade.delay(order: 0) == 0)
        #expect(VikuCascade.delay(order: 1) == 0.07)
        #expect(VikuCascade.delay(order: 200) == VikuCascade.delay(order: 10))
    }
}

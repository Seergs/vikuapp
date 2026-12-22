import Foundation
import VikuDesignSystem

#if os(iOS)
import CoreMotion
#endif

/// Small offsets that follow how the iPhone is tilted, so the welcome cards
/// seem to sit at different depths. Measured against how the phone is usually
/// held, so holding it still always brings the cards back to their place.
///
/// Not observable on purpose: the cards read it on each frame they already draw.
@MainActor
final class OnboardingTilt {
    private var current = CGVector.zero
    private var resting: CGVector?

    #if os(iOS)
    private var manager: CMMotionManager?
    #endif

    /// - Parameter depth: `0` stays still and `1` moves the most.
    func offset(depth: Double) -> CGSize {
        let reach = VikuSpacing.sm * depth
        return CGSize(width: current.dx * reach, height: current.dy * reach)
    }

    func start() {
        #if os(iOS)
        guard manager == nil else { return }
        let manager = CMMotionManager()
        guard manager.isDeviceMotionAvailable else { return }
        self.manager = manager
        manager.deviceMotionUpdateInterval = 1 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let gravity = motion?.gravity else { return }
            let tilt = CGVector(dx: gravity.x, dy: -gravity.y)
            MainActor.assumeIsolated { self?.follow(tilt) }
        }
        #endif
    }

    func stop() {
        #if os(iOS)
        manager?.stopDeviceMotionUpdates()
        manager = nil
        #endif
        current = .zero
        resting = nil
    }

    func follow(_ tilt: CGVector) {
        let resting = resting ?? tilt
        self.resting = CGVector(
            dx: resting.dx + (tilt.dx - resting.dx) * 0.01,
            dy: resting.dy + (tilt.dy - resting.dy) * 0.01,
        )
        // About 20 degrees reaches the full offset.
        let target = CGVector(
            dx: min(max((tilt.dx - resting.dx) / 0.35, -1), 1),
            dy: min(max((tilt.dy - resting.dy) / 0.35, -1), 1),
        )
        current.dx += (target.dx - current.dx) * 0.08
        current.dy += (target.dy - current.dy) * 0.08
    }
}

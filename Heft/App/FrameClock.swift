import UIKit

/// Calls back for every frame the screen draws. A display link keeps its target alive, so this stands between
/// it and its owner, and stops when the owner goes.
@MainActor
final class FrameClock {
    /// Gets the time at which the frame will be seen.
    var onFrame: ((CFTimeInterval) -> Void)?
    private var link: CADisplayLink?

    var isRunning: Bool { link != nil }

    deinit { link?.invalidate() }

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: Relay(self), selector: #selector(Relay.step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @MainActor
    private final class Relay: NSObject {
        private weak var clock: FrameClock?
        init(_ clock: FrameClock) { self.clock = clock }

        @objc func step(_ link: CADisplayLink) {
            guard let clock = clock else { return link.invalidate() }
            clock.onFrame?(link.targetTimestamp)
        }
    }
}

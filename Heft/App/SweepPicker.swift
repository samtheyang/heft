import UIKit

/// A grid whose items can be picked by sweeping over them. Items are counted from the first to the last.
@MainActor
protocol SweepPicking: AnyObject {
    var isPicking: Bool { get }
    /// The item at a point in the grid's content. Nil where there is none, or one that cannot be picked.
    func pickable(at point: CGPoint) -> Int?
    /// The item closest to a point. Nil between groups.
    func item(near point: CGPoint) -> Int?
    /// Starts picking if the user was not yet. Returns whether this sweep picks items or drops them.
    func beginSweep(at index: Int) -> Bool
    func sweep(_ change: Sweep.Change, adds: Bool)
    func endSweep()
}

/// Picks many items with one finger. Hold an item and move, or just move sideways while already picking.
/// Near the top or bottom edge the grid scrolls along. A finger that goes back drops what it picked.
@MainActor
final class SweepPicker: NSObject, UIGestureRecognizerDelegate {
    var isActive: Bool { sweep != nil }

    private weak var host: SweepPicking?
    private let grid: UICollectionView
    private let hold = UILongPressGestureRecognizer(target: nil, action: nil)
    private let slide = UIPanGestureRecognizer(target: nil, action: nil)
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private let clock = FrameClock()

    private var sweep: Sweep?
    private var adds = true
    /// Where the finger came down, and where it is now, on screen. The grid moves below it.
    private var start = CGPoint.zero
    private var finger = CGPoint.zero
    private var lastFrame: CFTimeInterval?

    /// While picking, a hold does what a tap would, so it can come sooner.
    private static let holdToBegin = 0.5
    private static let holdToSweep = 0.2
    /// How close to an edge the grid starts to scroll, and how fast it goes at the very edge.
    private static let edge: CGFloat = 70
    private static let speed: CGFloat = 1100

    init(_ grid: UICollectionView, for host: SweepPicking) {
        self.grid = grid
        self.host = host
        super.init()
        for gesture in [hold, slide] {
            gesture.addTarget(self, action: #selector(moved(_:)))
            gesture.delegate = self
            grid.addGestureRecognizer(gesture)
        }
        slide.maximumNumberOfTouches = 1
        // A sideways sweep has to be ruled out before the grid scrolls.
        grid.panGestureRecognizer.require(toFail: slide)
        clock.onFrame = { [weak self] in self?.scroll(at: $0) }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let isPicking = host?.isPicking ?? false
        hold.minimumPressDuration = isPicking ? Self.holdToSweep : Self.holdToBegin
        return gestureRecognizer === hold || isPicking
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard !isActive, host?.pickable(at: gestureRecognizer.location(in: grid)) != nil else { return false }
        guard gestureRecognizer === slide else { return true }
        let speed = slide.velocity(in: grid)
        return abs(speed.x) > abs(speed.y) * 1.5
    }

    @objc private func moved(_ gesture: UIGestureRecognizer) {
        switch gesture.state {
        case .began:
            // A slide is noticed only after some way, and starts where the finger came down.
            let back = gesture === slide ? slide.translation(in: grid) : .zero
            let point = gesture.location(in: grid)
            begin(at: CGPoint(x: point.x - back.x, y: point.y - back.y), now: point)
        case .changed:
            guard isActive else { return }
            finger = onScreen(gesture.location(in: grid))
            follow()
        case .ended, .cancelled, .failed:
            end()
        default:
            break
        }
    }

    private func begin(at point: CGPoint, now: CGPoint) {
        guard let host = host, let index = host.pickable(at: point) ?? host.pickable(at: now) else { return }
        haptic.impactOccurred()
        let first = Sweep(from: index)
        sweep = first
        (start, finger) = (onScreen(point), onScreen(now))
        adds = host.beginSweep(at: index)
        host.sweep(first.start, adds: adds)
        follow()
        clock.start()
    }

    private func end() {
        guard isActive else { return }
        clock.stop()
        sweep = nil
        lastFrame = nil
        host?.endSweep()
    }

    private func follow() {
        let point = CGPoint(x: finger.x + grid.contentOffset.x, y: finger.y + grid.contentOffset.y)
        guard let index = host?.item(near: point), let change = sweep?.reach(index) else { return }
        host?.sweep(change, adds: adds)
    }

    private func onScreen(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - grid.contentOffset.x, y: point.y - grid.contentOffset.y)
    }

    // MARK: Scrolling along

    private func scroll(at now: CFTimeInterval) {
        let seconds = CGFloat(min(max(now - (lastFrame ?? now), 0), 0.05))
        lastFrame = now
        // An item near an edge can be held without the grid running off.
        guard abs(finger.y - start.y) > 12 || abs(finger.x - start.x) > 12 else { return }
        let inset = grid.adjustedContentInset, top = inset.top, bottom = grid.bounds.height - inset.bottom
        let above = max(0, top + Self.edge - finger.y), below = max(0, finger.y - (bottom - Self.edge))
        let pull = min(max(above, below) / Self.edge, 1)
        guard pull > 0 else { return }
        let step = Self.speed * pull * pull * seconds * (above > 0 ? -1 : 1)
        let last = max(-top, grid.contentSize.height + inset.bottom - grid.bounds.height)
        let y = min(max(grid.contentOffset.y + step, -top), last)
        guard y != grid.contentOffset.y else { return }
        grid.contentOffset.y = y
        follow()
    }
}

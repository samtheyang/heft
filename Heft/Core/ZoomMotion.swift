import Foundation

/// What a zooming grid shows at one moment. Between two column counts both grids are drawn at the same
/// cell size, lined up on the item under the fingers, and one blends into the other.
struct ZoomStage: Equatable {
    /// The larger cells, drawn on top.
    let fewer: Int
    /// The smaller cells, drawn below. They always reach past the edges of the screen.
    var more: Int { fewer + 1 }
    /// 0 at `fewer` columns, 1 at `more`.
    let mix: Double
    /// How much of `more` shows through. It changes only halfway, so most of a pinch shows whole photos.
    let blend: Double
}

/// The column count of a grid from the first touch of a pinch until it comes to rest. While fingers are
/// down it follows them exactly. After that it is a spring that starts with the speed they had.
struct ZoomMotion {
    /// Picked by hand in a prototype: how long it takes to settle, and how far it may bounce.
    static let settle = 0.30
    static let bounce = 0.33
    /// Speeds are changes in the logarithm of the size, per second. At `fast` the bounce is at its full strength, and
    /// anything above `top` moves like `top`.
    private static let fast = 5.0
    private static let top = 4.2

    private enum Phase {
        case pinching(start: Double, log: Double, speed: Double, at: Double)
        case settling(Spring)
        case resting
    }

    /// `x` is how much larger the cells are than they will be, on a log scale, so that zooming in and
    /// out feel the same.
    private struct Spring {
        let target: Int
        var x: Double
        var v: Double
        let stiffness: Double
        let damping: Double
        /// The side it came from. Past the target it bounces as one grid and shows no other.
        let side: Double
        var isPast = false
        var at: Double
    }

    let limits: ClosedRange<Int>
    private(set) var columns: Double
    private var phase = Phase.resting

    init(columns: Double, limits: ClosedRange<Int>, at time: Double) {
        self.limits = limits
        self.columns = columns
        phase = .pinching(start: columns, log: 0, speed: 0, at: time)
    }

    var isMoving: Bool { if case .resting = phase { return false } else { return true } }

    /// The nearest real column count.
    var nearest: Int { min(max(Int(columns.rounded()), limits.lowerBound), limits.upperBound) }

    var stage: ZoomStage {
        let fewer = min(max(Int((columns + 1e-9).rounded(.down)), limits.lowerBound), limits.upperBound)
        let (large, small) = (1 / Double(fewer), 1 / Double(fewer + 1))
        let mix = min(max((large - 1 / columns) / (large - small), 0), 1)
        if case .settling(let spring) = phase, spring.isPast {
            return ZoomStage(fewer: fewer, mix: mix, blend: spring.target > fewer ? 1 : 0)
        }
        let t = min(max((mix - 0.2) / 0.6, 0), 1)
        return ZoomStage(fewer: fewer, mix: mix, blend: t * t * (3 - 2 * t))
    }

    /// `scale` is how far apart the fingers are, compared to where they started.
    mutating func pinch(scale: Double, at time: Double) {
        guard case .pinching(let start, let last, let speed, let at) = phase, scale > 0 else { return }
        let log = Foundation.log(scale), seconds = max(0.004, time - at)
        // Touches come unevenly, so the speed leans on the last few and not only on the newest.
        let share = min(max(seconds / 0.04, 0.15), 1)
        phase = .pinching(start: start, log: log, speed: speed + ((log - last) / seconds - speed) * share, at: time)
        columns = resisted(start / scale)
    }

    /// Past the last column count the grid gives way less and less.
    private func resisted(_ columns: Double) -> Double {
        let (low, high) = (Double(limits.lowerBound), Double(limits.upperBound))
        if columns < low { return low * pow(columns / low, 0.35) }
        if columns > high { return high * pow(columns / high, 0.35) }
        return columns
    }

    /// The fingers are gone. Returns where the grid will stop, a little further along after a quick pinch.
    /// With `isCalm`, for people who asked for less motion, it never bounces.
    mutating func release(at time: Double, isCalm: Bool = false) -> Int {
        guard case .pinching(_, _, let last, let at) = phase else { return nearest }
        // Fingers that rested before lifting were not moving any more.
        let speed = time - at > 0.09 ? 0 : last
        let aim = columns * exp(-min(max(speed, -2 * Self.top), 2 * Self.top) * 0.09)
        let target = min(max(Int(aim.rounded()), limits.lowerBound), limits.upperBound)
        let force = min(abs(speed) / Self.fast, 1)
        let settle = Self.settle * (1.12 - 0.26 * force)
        let x = Foundation.log(Double(target) / columns), v = min(max(speed, -Self.top), Self.top)
        phase = .settling(Spring(target: target, x: x, v: v, stiffness: 2 * Double.pi / settle,
                                 damping: isCalm ? 1.2 : 1 - Self.bounce * force,
                                 side: x == 0 ? (v > 0 ? -1 : 1) : (x > 0 ? 1 : -1), at: time))
        return target
    }

    /// Moves the spring on to `time`.
    mutating func advance(to time: Double) {
        guard case .settling(var spring) = phase else { return }
        // A late frame moves on by what a slow one would, so that nothing jumps.
        let seconds = min(max(time - spring.at, 0), 0.034)
        spring.at = time
        let steps = 4
        for _ in 0..<steps {
            let h = seconds / Double(steps), w = spring.stiffness
            spring.v += (-w * w * spring.x - 2 * spring.damping * w * spring.v) * h
            spring.x += spring.v * h
        }
        if spring.x * spring.side <= 0 { spring.isPast = true }
        if abs(spring.x) < 0.0008, abs(spring.v) < 0.02 {
            columns = Double(spring.target)
            phase = .resting
        } else {
            columns = Double(spring.target) / exp(spring.x)
            phase = .settling(spring)
        }
    }
}

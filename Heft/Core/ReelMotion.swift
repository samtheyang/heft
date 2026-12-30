import Foundation

/// Where a film reel stands under a fixed playhead, and how it moves. A drag slides it, and it stops where the
/// finger leaves it: it has no momentum, because that carries it past the place that was meant. A finger
/// that rests opens it until each picture is a single frame.
struct ReelMotion {
    /// Picked by hand in a prototype: how long a finger rests before the reel opens.
    static let hold = 0.35
    /// How far a finger may wander and still count as resting.
    static let slack = 5.0
    /// The width of one frame once the reel is open.
    static let frameWidth = 28.0
    /// The width of one second while it is closed. A long video gets less, so that it is never more than
    /// a few swipes long, and a very short one gets more.
    private static let secondWidth = 34.0
    private static let widths = 160.0...2000.0
    private static let opening = 0.32

    private struct Touch {
        var x: Double
        var restX: Double
        var restAt: Double
    }

    /// A picture on the reel: the frame it shows, and where it lies relative to the playhead.
    struct Tile: Equatable {
        let frame: Int
        let x: Double
        let width: Double
    }

    let length: Double
    let rate: Double
    /// The frames in the video. Always at least one.
    let frames: Int
    private let closedScale: Double
    private(set) var time = 0.0
    private(set) var isOpen = false
    /// 0 when closed, 1 when each picture is one frame. Goes slightly past either on the way.
    private(set) var openness = 0.0
    private var openSpeed = 0.0
    private var touch: Touch?
    private var clock = 0.0

    init(length: Double, rate: Double) {
        self.length = max(length, 0.01)
        self.rate = rate.isFinite && rate >= 1 ? rate : 30
        frames = max(1, Int((self.length * self.rate).rounded()))
        let width = min(max(self.length * Self.secondWidth, Self.widths.lowerBound), Self.widths.upperBound)
        closedScale = min(width / self.length, Self.frameWidth * self.rate)
    }

    var isTouched: Bool { touch != nil }
    var isMoving: Bool { isTouched || openness != (isOpen ? 1 : 0) }

    /// Points per second of video. It grows by equal factors, so opening looks even from start to end.
    var scale: Double {
        let t = min(max(openness, 0), 1), share = t * t * (3 - 2 * t)
        return closedScale * pow(Self.frameWidth * rate / closedScale, share)
    }

    /// The frame under the playhead.
    var frame: Int { min(max(Int(time * rate), 0), frames - 1) }

    /// Which frame of its second the playhead is on, counted from 1.
    var place: (second: Int, frame: Int, count: Int) {
        // The tiny shift keeps a frame that starts exactly on a second from landing in the one before.
        let second = Int(Double(frame) / rate + 1e-9), first = Int((Double(second) * rate - 1e-6).rounded(.up))
        let next = Int((Double(second + 1) * rate - 1e-6).rounded(.up))
        return (second, frame - first + 1, next - first)
    }

    /// The middle of a frame. A player asked for its very start can show the one before.
    func middle(of frame: Int) -> Double { min((Double(frame) + 0.5) / rate, length) }

    // MARK: Moving

    /// Follows a player. A finger takes precedence.
    mutating func follow(_ time: Double) {
        if !isTouched { self.time = clamped(time) }
    }

    mutating func jump(toFrame frame: Int) {
        time = middle(of: min(max(frame, 0), frames - 1))
    }

    /// Also takes a new grip, when a second finger comes or goes and the touch jumps.
    mutating func press(x: Double, at now: Double) {
        clock = now
        touch = Touch(x: x, restX: x, restAt: now)
    }

    mutating func move(x: Double, at now: Double) {
        guard var touch = touch else { return }
        time = clamped(time + (touch.x - x) / scale)
        touch.x = x
        if abs(x - touch.restX) > Self.slack { (touch.restX, touch.restAt) = (x, now) }
        self.touch = touch
    }

    /// Ends a touch. The frame under the playhead stays, however fast the finger was.
    mutating func lift() {
        guard isTouched else { return }
        touch = nil
        isOpen = false
        jump(toFrame: frame)
    }

    mutating func advance(to now: Double) {
        let seconds = min(max(now - clock, 0), 0.05)
        clock = now
        if let touch = touch, !isOpen, now - touch.restAt >= Self.hold { isOpen = true }
        let goal = isOpen ? 1.0 : 0, w = 2 * Double.pi / Self.opening, steps = 4
        for _ in 0..<steps {
            let h = seconds / Double(steps)
            openSpeed += (-w * w * (openness - goal) - 1.72 * w * openSpeed) * h
            openness += openSpeed * h
        }
        if abs(openness - goal) < 0.001, abs(openSpeed) < 0.02 { (openness, openSpeed) = (goal, 0) }
    }

    private func clamped(_ time: Double) -> Double { min(max(time.isFinite ? time : 0, 0), length) }

    // MARK: Pictures

    /// How many frames one picture stands for: as few as fit.
    var framesPerTile: Int {
        let single = [1, 2, 3, 5, 10, 15].filter { Double($0) < rate }
        let seconds = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800].map { Int((Double($0) * rate).rounded()) }
        return (single + seconds).first { Double($0) / rate * scale >= 27 } ?? seconds.last!
    }

    /// The pictures within `reach` points on either side of the playhead, from left to right.
    func tiles(reach: Double) -> [Tile] {
        let each = framesPerTile, width = Double(each) / rate * scale, start = -time * scale
        let first = max(0, Int((-reach - start) / width)), end = length * scale + start
        var result: [Tile] = []
        var k = first
        while k * each < frames {
            let x = start + Double(k) * width
            guard x < min(reach, end) else { break }
            result.append(Tile(frame: k * each, x: x, width: width))
            k += 1
        }
        return result
    }
}

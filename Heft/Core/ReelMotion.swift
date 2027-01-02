import Foundation

/// Where a film reel stands under a fixed playhead, and how it moves. A drag slides it and a flick rolls on a
/// little. A finger that rests opens it until each picture is a single frame.
struct ReelMotion {
    /// How long a finger rests before the reel opens.
    static let hold = 0.7
    /// How far a finger may wander and still count as resting.
    static let slack = 5.0
    /// How quickly a flick dies, per second. It rolls on by its speed divided by this. The prototype had 3.2,
    /// which rolled twice as far and past the place that was meant.
    static let drag = 6.4
    /// In points per second. A finger slower than the first is placing the reel, so it does not roll at all.
    /// From the second on it rolls fully, and in between by a share, so that nothing jumps.
    static let flicks = 100.0...300.0
    /// The width of one frame once the reel is open.
    static let frameWidth = 28.0
    /// The width of one second while it is closed. A long video gets less, so that it is never more than
    /// a few swipes long, and a very short one gets more.
    private static let secondWidth = 34.0
    private static let widths = 160.0...2000.0
    private static let opening = 0.32

    private struct Touch {
        var x: Double
        /// When it last moved, and how fast. In points per second.
        var at: Double
        var speed = 0.0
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
    /// Seconds of video per second, while the reel rolls on by itself.
    private var roll = 0.0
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
    var isRolling: Bool { roll != 0 }
    var isMoving: Bool { isTouched || isRolling || openness != (isOpen ? 1 : 0) }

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

    /// Follows a player. A finger or a flick takes precedence.
    mutating func follow(_ time: Double) {
        if !isTouched, !isRolling { self.time = clamped(time) }
    }

    /// Also stops a reel that rolls.
    mutating func jump(toFrame frame: Int) {
        roll = 0
        time = middle(of: min(max(frame, 0), frames - 1))
    }

    mutating func press(x: Double, at now: Double) {
        roll = 0
        clock = now
        touch = Touch(x: x, at: now, restX: x, restAt: now)
    }

    mutating func move(x: Double, at now: Double) {
        // The last touch usually repeats the place before it, which says nothing about the speed.
        guard var touch = touch, x != touch.x else { return }
        time = clamped(time + (touch.x - x) / scale)
        // Touches come unevenly, so the speed leans on the last few and not only on the newest.
        let seconds = max(0.004, now - touch.at), share = min(max(seconds / 0.04, 0.15), 1)
        touch.speed += ((touch.x - x) / seconds - touch.speed) * share
        (touch.x, touch.at) = (x, now)
        if abs(x - touch.restX) > Self.slack { (touch.restX, touch.restAt) = (x, now) }
        self.touch = touch
    }

    /// Ends a touch. `isCancelled` says that iOS took it away, which is never a flick.
    mutating func lift(at now: Double, isCancelled: Bool = false) {
        guard let touch = touch else { return }
        self.touch = nil
        jump(toFrame: frame)
        // Frame by frame never rolls on, and neither does a finger that stopped before it lifted.
        if !isOpen, !isCancelled, now - touch.at < 0.06 {
            let slow = Self.flicks.lowerBound, share = (abs(touch.speed) - slow) / (Self.flicks.upperBound - slow)
            roll = touch.speed * min(max(share, 0), 1) / scale
        }
        isOpen = false
    }

    mutating func advance(to now: Double) {
        let seconds = min(max(now - clock, 0), 0.05)
        clock = now
        if let touch = touch, !isOpen, now - touch.restAt >= Self.hold { isOpen = true }
        if isRolling {
            let left = exp(-seconds * Self.drag)
            time = clamped(time + roll * (1 - left) / Self.drag)
            roll *= left
            if abs(roll) * scale < 10 || time == 0 || time == length { jump(toFrame: frame) }
        }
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

    /// When the pictures of a closed reel are from, in the order that makes it look finished soonest: what is on
    /// screen from the playhead outwards, then a few over the whole video, then the rest.
    func pictureTimes(width: Double) -> [Double] {
        let each = framesPerTile, all = Array(stride(from: 0, to: frames, by: each))
        let near = all.sorted { abs($0 + each / 2 - frame) < abs($1 + each / 2 - frame) }
        let onScreen = near.prefix { abs(Double($0 - frame)) <= width / 2 / scale * rate + Double(each) }
        let few = stride(from: 0, to: all.count, by: max(1, all.count / 12)).map { all[$0] }
        var known = Set<Int>()
        return (onScreen + few + near).filter { known.insert($0).inserted }.map { middle(of: $0) }
    }

    /// Seconds that one picture of the closed reel stands for.
    var tileSeconds: Double { Double(framesPerTile) / rate }

    /// The frames that an open reel of this width shows, in order.
    func openFrames(width: Double) -> Range<Int> {
        let reach = Int((width / 2 / Self.frameWidth).rounded(.up)) + 1
        return max(0, frame - reach)..<min(frames, frame + reach + 1)
    }

    /// The finger has rested for half the time it takes to open the reel. Getting the pictures takes as long as the
    /// rest of it, so this is when to ask for them.
    var isAboutToOpen: Bool { !isOpen && touch.map { clock - $0.restAt >= Self.hold / 2 } ?? false }
}

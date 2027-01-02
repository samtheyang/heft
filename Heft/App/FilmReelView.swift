import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The film reel under a video. It slides below a fixed playhead, and a flick rolls on a little.
/// Resting the finger opens it until each picture is one frame.
final class FilmReelView: UIView {
    static let height: CGFloat = 70

    /// The finger came down.
    var onPress: (() -> Void)?
    /// The finger or a flick brought another frame under the playhead, or the reel opened.
    var onScrub: (() -> Void)?
    /// The finger is gone and the reel has come to rest.
    var onRest: (() -> Void)?
    /// Where the video is while it plays, and nil while it does not.
    var playing: (() -> Double?)?
    var pictures: ReelPictures? {
        didSet {
            oldValue?.onChange = nil
            pictures?.onChange = { [weak self] in self?.draw() }
            wanted = nil
            draw()
        }
    }
    /// Shown until the first picture is there.
    var poster: UIImage? { didSet { draw() } }
    /// How much of the video has been downloaded around the playhead, in seconds. Nil when all of it is here.
    var buffered: ClosedRange<Double>? { didSet { if buffered != oldValue { draw() } } }

    private(set) var motion = ReelMotion(length: 1, rate: 30)
    private let clock = FrameClock()
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    /// What the pictures were last asked for.
    private var wanted: Wanted?
    private enum Wanted: Equatable {
        case closed(frame: Int, each: Int, width: CGFloat)
        case open(Range<Int>, rate: Double)
    }

    private let strip = CALayer()
    private let bufferLine = CALayer()
    private let playhead = CALayer()
    private var tiles: [CALayer] = []
    private var shown: [CGImage?] = []
    /// What the library shows before and after this video, nearest first.
    private var before: [UIImageView] = []
    private var after: [UIImageView] = []

    private static let closedHeight: CGFloat = 42
    private static let openHeight: CGFloat = 54
    private static let neighborSize = CGSize(width: 23, height: 34)
    static let neighborCount = 8

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        strip.masksToBounds = true
        strip.cornerRadius = 7
        strip.backgroundColor = UIColor(white: 0.1, alpha: 1).cgColor
        bufferLine.backgroundColor = UIColor(white: 1, alpha: 0.5).cgColor
        bufferLine.cornerRadius = 1
        playhead.backgroundColor = UIColor.white.cgColor
        playhead.cornerRadius = 1.5
        playhead.shadowColor = UIColor.black.cgColor
        playhead.shadowOpacity = 0.8
        playhead.shadowRadius = 3
        playhead.shadowOffset = .zero
        layer.addSublayer(strip)
        layer.addSublayer(bufferLine)
        before = (0..<Self.neighborCount).map { _ in makeNeighbor() }
        after = (0..<Self.neighborCount).map { _ in makeNeighbor() }
        layer.addSublayer(playhead)

        clock.onFrame = { [weak self] in self?.step(to: $0) }
        let finger = FingerRecognizer(target: nil, action: nil)
        finger.onDown = { [weak self] in self?.press($0, at: $1) }
        finger.onMove = { [weak self] in self?.move($0, at: $1) }
        finger.onUp = { [weak self] in self?.lift(at: $0, isCancelled: $1) }
        addGestureRecognizer(finger)

        isAccessibilityElement = true
        accessibilityLabel = "Position"
        accessibilityTraits = .adjustable
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    private func makeNeighbor() -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFill
        view.clipsToBounds = true
        view.alpha = 0.55
        view.isHidden = true
        addSubview(view)
        return view
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        draw()
    }

    /// Asks for the pictures of a reel that is not on screen yet.
    func prepare(width: CGFloat) {
        pictures?.want(motion.pictureTimes(width: Double(width)), tile: motion.tileSeconds)
    }

    // MARK: State

    var isTouched: Bool { motion.isTouched }

    /// What the video is known to be. Its exact length and frame rate arrive only after it has opened.
    func setVideo(length: Double, rate: Double) {
        var next = ReelMotion(length: length, rate: rate)
        guard !motion.isMoving, next.length != motion.length || next.rate != motion.rate else { return }
        next.follow(motion.time)
        motion = next
        draw()
    }

    /// Goes to where the video is, and moves along if it plays. Does nothing while a finger or a flick moves it.
    func follow(_ seconds: Double) {
        guard !motion.isTouched, !motion.isRolling else { return }
        if motion.time != seconds {
            motion.follow(seconds)
            draw()
        }
        if playing?() != nil { clock.start() }
    }

    /// Ends a flick right where it is.
    func stopRolling() {
        guard motion.isRolling else { return }
        motion.jump(toFrame: motion.frame)
        draw()
        onRest?()
    }

    func setNeighbor(_ image: UIImage, step: Int) {
        let views = step < 0 ? before : after, index = abs(step) - 1
        guard views.indices.contains(index) else { return }
        views[index].image = image
        draw()
    }

    // MARK: Touch

    private func press(_ x: CGFloat, at time: TimeInterval) {
        motion.press(x: Double(x), at: time)
        haptic.prepare()
        clock.start()
        onPress?()
    }

    private func move(_ x: CGFloat, at time: TimeInterval) {
        let last = motion.frame
        motion.move(x: Double(x), at: time)
        if motion.frame != last { onScrub?() }
    }

    private func lift(at time: TimeInterval, isCancelled: Bool) {
        motion.lift(at: time, isCancelled: isCancelled)
        if motion.isRolling { onScrub?() } else { onRest?() }
    }

    private func step(to now: CFTimeInterval) {
        let wasOpen = motion.isOpen, wasRolling = motion.isRolling, last = motion.frame
        motion.advance(to: now)
        if wasRolling, !motion.isRolling { onRest?() } else if wasRolling, motion.frame != last { onScrub?() }
        if motion.isOpen, !wasOpen {
            haptic.impactOccurred()
            onScrub?()
        }
        let position = playing?()
        if let position = position { motion.follow(position) }
        draw()
        if !motion.isMoving, position == nil { clock.stop() }
    }

    override func accessibilityIncrement() { nudge(1) }
    override func accessibilityDecrement() { nudge(-1) }

    /// VoiceOver moves by one picture.
    private func nudge(_ step: Int) {
        onPress?()
        motion.jump(toFrame: motion.frame + step * motion.framesPerTile)
        draw()
        onRest?()
    }

    // MARK: Drawing

    private func draw() {
        guard bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let width = bounds.width, middle = width / 2, top = bounds.midY
        let openness = CGFloat(motion.openness), tall = Self.closedHeight + (Self.openHeight - Self.closedHeight) * openness
        let start = middle - CGFloat(motion.time * motion.scale), end = start + CGFloat(motion.length * motion.scale)
        // An open reel is far wider than any layer may be, so only what is near the screen is there.
        let left = max(start, -20), right = max(left, min(end, width + 20))
        strip.frame = CGRect(x: left, y: top - tall / 2, width: right - left, height: tall)

        let now = motion.tiles(reach: Double(middle) + 20), gap = max(0, 1.5 * openness)
        while tiles.count < now.count {
            let tile = CALayer()
            tile.contentsGravity = .resizeAspectFill
            tile.masksToBounds = true
            strip.addSublayer(tile)
            tiles.append(tile)
            shown.append(nil)
        }
        for (index, tile) in tiles.enumerated() {
            tile.isHidden = index >= now.count
            guard index < now.count else { continue }
            tile.frame = CGRect(x: middle + CGFloat(now[index].x) - left, y: 0, width: CGFloat(now[index].width) - gap, height: tall)
            let image = pictures?.image(for: now[index].frame, at: motion.middle(of: now[index].frame), isOpen: motion.openness > 0.5) ?? poster?.cgImage
            if image !== shown[index] {
                shown[index] = image
                tile.contents = image
            }
        }

        let line = buffered.map { (CGFloat($0.lowerBound * motion.scale), CGFloat($0.upperBound * motion.scale)) }
        bufferLine.isHidden = line == nil
        if let line = line {
            let from = max(start + line.0, left), to = min(start + line.1, right)
            bufferLine.frame = CGRect(x: from, y: top + tall / 2 + 3, width: max(0, to - from), height: 2)
        }
        let size = Self.neighborSize
        for (index, view) in before.enumerated() { place(view, x: start - 12 - CGFloat(index + 1) * (size.width + 3)) }
        for (index, view) in after.enumerated() { place(view, x: end + 12 + CGFloat(index) * (size.width + 3)) }
        playhead.frame = CGRect(x: middle - 1.5, y: top - tall / 2 - 5, width: 3, height: tall + 10)
        order()
    }

    private func place(_ view: UIImageView, x: CGFloat) {
        let size = Self.neighborSize
        view.isHidden = view.image == nil || x > bounds.width || x < -size.width
        if !view.isHidden { view.frame = CGRect(x: x, y: bounds.midY - size.height / 2, width: size.width, height: size.height) }
    }

    /// Asks for the pictures around the playhead. While the reel closes, the ones it has are stretched.
    private func order() {
        guard let pictures = pictures else { return }
        if motion.isOpen || motion.isAboutToOpen {
            let frames = motion.openFrames(width: Double(bounds.width))
            guard wanted != .open(frames, rate: motion.rate) else { return }
            wanted = .open(frames, rate: motion.rate)
            pictures.want(frames: frames, rate: motion.rate)
        } else if motion.openness == 0 {
            let each = motion.framesPerTile, next = Wanted.closed(frame: motion.frame / each, each: each, width: bounds.width)
            guard wanted != next else { return }
            wanted = next
            pictures.want(motion.pictureTimes(width: Double(bounds.width)), tile: motion.tileSeconds)
        }
    }
}

/// Follows one finger from the first touch to the last, and leaves out no place it has been. The recognizers in
/// UIKit skip some when a finger is quick, and the reel would fall behind it.
///
/// It recognizes at once, so neither the pages nor a drag to close can take the finger away.
private final class FingerRecognizer: UIGestureRecognizer {
    /// The times are when the screen felt the finger. Hearing of it can take longer.
    var onDown: ((_ x: CGFloat, _ time: TimeInterval) -> Void)?
    var onMove: ((_ x: CGFloat, _ time: TimeInterval) -> Void)?
    var onUp: ((_ time: TimeInterval, _ isCancelled: Bool) -> Void)?
    private var finger: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            if finger == nil {
                finger = touch
                state = .began
                onDown?(touch.preciseLocation(in: view).x, touch.timestamp)
            } else {
                ignore(touch, for: event)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger = finger, touches.contains(finger) else { return }
        onMove?(finger.preciseLocation(in: view).x, finger.timestamp)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger = finger, touches.contains(finger) else { return }
        onMove?(finger.preciseLocation(in: view).x, finger.timestamp)
        letGo(isCancelled: false)
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger = finger, touches.contains(finger) else { return }
        letGo(isCancelled: true)
        state = .cancelled
    }

    /// Also runs when something else ends the gesture.
    override func reset() {
        super.reset()
        letGo(isCancelled: true)
    }

    private func letGo(isCancelled: Bool) {
        guard let last = finger else { return }
        finger = nil
        onUp?(last.timestamp, isCancelled)
    }
}

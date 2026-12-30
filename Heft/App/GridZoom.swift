import UIKit

/// A cell that loads a picture, which has to stop when nobody can see it.
protocol LoadingCell: UICollectionViewCell {
    func stopLoading()
}

/// Draws a grid while a pinch changes its columns. The real grid stays still underneath. On top of it lie two
/// spare grids with the column counts on either side of the current size, scaled and lined up so that the
/// item under the fingers never leaves them.
///
/// The real grid gets its new columns the moment the fingers lift. What follows is only for the eye, so a
/// tap or a scroll never waits for it.
@MainActor
final class GridZoom: NSObject, UIGestureRecognizerDelegate {
    /// What the fingers are on, as shares of its frame, and where on the screen they are.
    private struct Held {
        let section: Int
        /// Nil for a group's header, when the group has no items to show.
        let row: Int?
        let share: CGPoint
        let finger: CGPoint
    }

    @MainActor
    private final class Spare {
        let layout = GridLayout()
        let view: UICollectionView
        /// Nil when what it shows is out of date.
        var columns: Int?
        /// Where the held point is on screen once the grid rests with these columns.
        var rest = CGPoint.zero
        /// How far the view goes past the top and bottom of the stage, so that it still fills the stage when it
        /// is drawn smaller.
        var reach: CGFloat = 0
        private let fade = UIView()
        private let solid = UIView()

        init() {
            view = UICollectionView(frame: .zero, collectionViewLayout: layout)
            solid.backgroundColor = .black
            fade.addSubview(solid)
        }

        /// Lets what lies below show through by `amount`, but only between `edges`, which is where there is
        /// something below. Outside of them it would show nothing but the background.
        func fade(by amount: Double, between edges: ClosedRange<CGFloat>) {
            guard amount > 0 else { view.mask = nil; return }
            let size = view.bounds.size
            fade.frame = view.bounds
            fade.backgroundColor = UIColor.black.withAlphaComponent(CGFloat(1 - amount))
            // The grid below is wider, so it can fall short on one side only.
            let side = edges.lowerBound > 0 ? 0...edges.lowerBound : min(edges.upperBound, size.width)...size.width
            solid.frame = CGRect(x: side.lowerBound, y: 0, width: side.upperBound - side.lowerBound, height: size.height)
            if view.mask == nil { view.mask = fade }
        }
    }

    /// Holds the real grid and clips everything drawn over it.
    let stage = UIView()
    /// Gives the real grid its new columns and scroll position.
    var onChange: ((_ columns: Int, _ offset: CGFloat) -> Void)?
    /// The last frame has been drawn.
    var onEnd: (() -> Void)?
    private(set) var isActive = false

    private let grid: UICollectionView
    private let layout: GridLayout
    private let setUpSpare: (UICollectionView) -> Void
    private let limits: ClosedRange<Int>
    private let backdrop = UIView()
    private lazy var spares: [Spare] = (0..<2).map { _ in makeSpare() }
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    private var motion: ZoomMotion?
    private var held: Held?
    private var lastTick = 0
    private let clock = FrameClock()

    /// `setUpSpare` registers cells and connects the data source.
    init(grid: UICollectionView, layout: GridLayout, limits: ClosedRange<Int>, setUpSpare: @escaping (UICollectionView) -> Void) {
        self.grid = grid
        self.layout = layout
        self.limits = limits
        self.setUpSpare = setUpSpare
        super.init()
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.delegate = self
        grid.addGestureRecognizer(pinch)
        stage.clipsToBounds = true
        stage.addSubview(grid)
        grid.frame = stage.bounds
        grid.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backdrop.backgroundColor = .systemBackground
        backdrop.isHidden = true
        backdrop.isUserInteractionEnabled = false
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        stage.addSubview(backdrop)
        clock.onFrame = { [weak self] in self?.step(to: $0) }
    }

    private func makeSpare() -> Spare {
        let spare = Spare()
        spare.view.backgroundColor = .systemBackground
        spare.view.isUserInteractionEnabled = false
        spare.view.accessibilityElementsHidden = true
        spare.view.showsVerticalScrollIndicator = false
        // It is placed by hand, and scaling it must not change its insets.
        spare.view.contentInsetAdjustmentBehavior = .never
        spare.view.scrollsToTop = false
        // Room to stand anywhere, also past the ends of the content.
        spare.view.contentInset = UIEdgeInsets(top: 10_000, left: 0, bottom: 10_000, right: 0)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            for edge in [spare.view.topEdgeEffect, spare.view.bottomEdgeEffect] { edge.isHidden = true }
        }
        #endif
        spare.view.isHidden = true
        setUpSpare(spare.view)
        stage.addSubview(spare.view)
        return spare
    }

    // MARK: Pinch

    /// A pinch often starts as a scroll. Without this the scroll would win and the pinch never begin.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer === grid.panGestureRecognizer
    }

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began:
            grid.isScrollEnabled = false
            layout.leastHeight = 0
            begin(at: pinch.location(in: stage))
        case .changed:
            // One finger left says nothing about size.
            if pinch.numberOfTouches < 2 { return letGo() }
            follow(scale: pinch.scale)
        case .ended, .cancelled, .failed:
            letGo()
        default:
            break
        }
    }

    private func letGo() {
        release()
        grid.isScrollEnabled = true
    }

    /// `finger` is in the stage's coordinates.
    private func begin(at finger: CGPoint) {
        // A new pinch can catch the last one while it settles, and goes on from the size it had.
        let caught = motion.map { abs($0.columns - Double(layout.columns)) < 0.5 ? $0.columns : nil } ?? nil
        end()
        backdrop.frame = stage.bounds
        guard let held = hold(finger) else { return }
        self.held = held
        isActive = true
        motion = ZoomMotion(columns: caught ?? Double(layout.columns), limits: limits, at: CACurrentMediaTime())
        lastTick = layout.columns
        haptic.prepare()
    }

    private func follow(scale: CGFloat) {
        guard isActive else { return }
        motion?.pinch(scale: Double(scale), at: CACurrentMediaTime())
        if let nearest = motion?.nearest { tick(nearest) }
        draw()
    }

    private func release() {
        guard isActive, !clock.isRunning,
              let target = motion?.release(at: CACurrentMediaTime(), isCalm: UIAccessibility.isReduceMotionEnabled) else { return }
        tick(target)
        if target != layout.columns, let held = held {
            onChange?(target, offset(for: held, in: layout.geometry(columns: target)))
        }
        clock.start()
    }

    /// Shows the real grid at once. Does nothing when no zoom is on screen.
    func end() {
        guard isActive else { return }
        clock.stop()
        motion = nil
        held = nil
        isActive = false
        // Before the first movement there is nothing to put away.
        guard !backdrop.isHidden else { onEnd?(); return }
        backdrop.isHidden = true
        for spare in spares {
            spare.columns = nil
            spare.view.isHidden = true
            spare.view.mask = nil
            for cell in spare.view.visibleCells { (cell as? LoadingCell)?.stopLoading() }
        }
        onEnd?()
    }

    private func step(to now: CFTimeInterval) {
        motion?.advance(to: now)
        draw()
        if motion?.isMoving != true { end() }
    }

    private func tick(_ columns: Int) {
        guard columns != lastTick else { return }
        lastTick = columns
        haptic.impactOccurred()
        haptic.prepare()
    }

    // MARK: Drawing

    private func draw() {
        guard let now = motion?.stage, let columns = motion?.columns, let held = held else { return }
        backdrop.isHidden = false
        let wanted = now.mix > 0 ? [now.fewer, now.more] : [now.fewer]
        let shown = wanted.map { spare(showing: $0, keeping: wanted) }
        let large = shown[0], small = shown.last ?? shown[0]
        let point = CGPoint(x: large.rest.x + (small.rest.x - large.rest.x) * now.mix,
                            y: large.rest.y + (small.rest.y - large.rest.y) * now.mix)
        for (spare, count) in zip(shown, wanted) {
            // At rest a grid has its own size, and k is 1.
            let k = layout.style.scale(of: count, as: columns, width: stage.bounds.width)
            if layout.headerHeight > 0 || layout.style.isSteady {
                spare.layout.pose = GridLayout.Pose(scale: k, left: spare.layout.pose.left)
                spare.layout.invalidateLayout()
                spare.layout.refresh()
            }
            // Only now does the layout say how far to the right the held point is.
            let x = place(of: held, in: spare.layout.geometry).x
            spare.layout.pose = GridLayout.Pose(scale: k, left: point.x - k * x)
            // Keeps the held point in one place inside the view, whatever the headers above it do.
            spare.view.contentOffset.y = place(of: held, in: spare.layout.geometry).y - spare.rest.y - spare.reach
            let center = CGPoint(x: stage.bounds.midX, y: stage.bounds.midY)
            spare.view.transform = CGAffineTransform(
                a: k, b: 0, c: 0, d: k,
                tx: point.x - k * x - center.x + k * center.x,
                ty: point.y - k * spare.rest.y - center.y + k * center.y)
        }
        for spare in spares { spare.view.isHidden = !shown.contains { $0 === spare } }
        small.view.mask = nil
        let above = large.layout.pose, below = small.layout.pose
        let left = (below.left - above.left) / above.scale
        large.fade(by: shown.count > 1 ? now.blend : 0,
                   between: left...(left + stage.bounds.width * below.scale / above.scale))
        stage.bringSubviewToFront(large.view)
    }

    /// The spare with this many columns. Fills one that `wanted` has no use for when neither has them yet.
    private func spare(showing columns: Int, keeping wanted: [Int]) -> Spare {
        if let spare = spares.first(where: { $0.columns == columns }) { return spare }
        let spare = spares.first { spare in !wanted.contains { $0 == spare.columns } } ?? spares[0]
        spare.columns = columns
        spare.view.transform = .identity
        // Drawn over a grid with one more column, it shrinks to n / (n + 1) of its size at most.
        spare.reach = (stage.bounds.height / CGFloat(columns)).rounded(.up)
        spare.view.frame = stage.bounds.insetBy(dx: 0, dy: -spare.reach)
        spare.layout.pose = GridLayout.Pose(scale: 1, left: 0)
        spare.layout.columns = columns
        spare.layout.style = layout.style
        spare.layout.headerHeight = layout.headerHeight
        spare.layout.counts = layout.counts
        spare.view.reloadData()
        spare.layout.invalidateLayout()
        spare.layout.refresh()
        if let held = held {
            let point = place(of: held, in: spare.layout.geometry), offset = self.offset(for: held, in: spare.layout.geometry)
            spare.rest = CGPoint(x: point.x, y: point.y - offset)
            spare.view.contentOffset = CGPoint(x: 0, y: offset - spare.reach)
        }
        spare.view.layoutIfNeeded()
        return spare
    }

    private func hold(_ finger: CGPoint) -> Held? {
        let geometry = layout.geometry, y = finger.y + grid.contentOffset.y
        let path = grid.indexPathForItem(at: CGPoint(x: finger.x, y: y))
        guard let section = path?.section ?? geometry.section(atY: y), layout.counts.indices.contains(section) else { return nil }
        // Between cells and over headers, the first item of the nearest row does.
        let row = path?.item ?? geometry.firstItem(atY: y).flatMap { $0.section == section ? $0.row : nil }
        let frame = row.map { geometry.itemFrame(section: section, row: $0) } ?? geometry.headerFrame(section: section)
        let share = CGPoint(x: min(max((finger.x - frame.minX) / max(frame.width, 1), 0), 1),
                            y: min(max((y - frame.minY) / max(frame.height, 1), 0), 1))
        return Held(section: section, row: row, share: share, finger: finger)
    }

    /// The scroll position that keeps the held point under the finger, as far as the ends of the grid allow.
    private func offset(for held: Held, in geometry: GridGeometry) -> CGFloat {
        let inset = grid.adjustedContentInset
        let bottom = max(-inset.top, geometry.contentHeight + inset.bottom - stage.bounds.height)
        return min(max(place(of: held, in: geometry).y - held.finger.y, -inset.top), bottom)
    }

    /// The held point in the content of a grid with this geometry.
    private func place(of held: Held, in geometry: GridGeometry) -> CGPoint {
        let frame = held.row.map { geometry.itemFrame(section: held.section, row: $0) } ?? geometry.headerFrame(section: held.section)
        return CGPoint(x: frame.minX + held.share.x * frame.width, y: frame.minY + held.share.y * frame.height)
    }
}

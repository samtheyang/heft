import UIKit

/// Shows one view as large as fits, and lets the user zoom in on it with a pinch or a double tap.
final class ZoomView: UIScrollView, UIScrollViewDelegate {
    /// The fingers have let go and the zoom is where it will stay.
    var onZoomEnd: (() -> Void)?
    var isZoomed: Bool { zoomScale > minimumZoomScale * 1.01 }
    private(set) lazy var doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))

    private let content: UIView
    /// The size of the content before any zoom.
    private var fit = CGSize.zero

    init(_ content: UIView) {
        self.content = content
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        addSubview(content)
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    /// Call on every layout. Only a new size zooms back out. `side` is how long the longer side is in sharp points.
    func lay(out fit: CGSize, in bounds: CGRect, side: CGFloat) {
        guard frame.size != bounds.size || self.fit != fit else { return }
        zoomScale = 1
        frame = bounds
        self.fit = fit
        content.frame = CGRect(origin: .zero, size: fit)
        contentSize = fit
        guard fit.width > 0, fit.height > 0 else { return }
        maximumZoomScale = max(3, 1.5 * side / max(fit.width, fit.height), fillScale)
        center()
    }

    func zoomOut() { zoomScale = 1 }

    /// The zoom at which the content covers the screen.
    private var fillScale: CGFloat {
        guard fit.width > 0, fit.height > 0 else { return 1 }
        return max(bounds.width / fit.width, bounds.height / fit.height)
    }

    private func center() {
        let x = max(0, (bounds.width - contentSize.width) / 2)
        let y = max(0, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) { onZoomEnd?() }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        guard !isZoomed else { return setZoomScale(minimumZoomScale, animated: true) }
        let scale = min(max(fillScale, 2.5), maximumZoomScale)
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        let point = tap.location(in: content)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}

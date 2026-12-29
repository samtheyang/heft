import UIKit

/// The pill on the right edge. Dragging it moves through the whole library.
final class ScrubberView: UIControl {
    /// 0 at the top of the library, 1 at the end.
    var fraction: CGFloat = 0 {
        didSet { if fraction != oldValue { placeHandle() } }
    }
    private(set) var isDragging = false
    var onDrag: ((CGFloat) -> Void)?
    var onDragEnd: (() -> Void)?

    private let handle = UIView()
    private let arrows = UIImageView()
    private let bubble = UIView()
    private let label = UILabel()
    private let haptic = UISelectionFeedbackGenerator()
    private var lastHaptic: CFTimeInterval = 0
    private var lastPoke: CFTimeInterval = 0
    private var grip: CGFloat = 0
    private static let handleSize = CGSize(width: 30, height: 52)

    override init(frame: CGRect) {
        super.init(frame: frame)
        alpha = 0
        accessibilityElementsHidden = true
        handle.isUserInteractionEnabled = false
        handle.backgroundColor = .secondarySystemBackground
        handle.layer.cornerRadius = Self.handleSize.height / 2
        handle.layer.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        arrows.image = UIImage(systemName: "chevron.up.chevron.down",
                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        arrows.contentMode = .center
        arrows.tintColor = .secondaryLabel
        handle.addSubview(arrows)
        bubble.isUserInteractionEnabled = false
        bubble.backgroundColor = .heftTint
        bubble.alpha = 0
        label.textColor = .systemBackground
        label.textAlignment = .center
        label.font = UIFontMetrics(forTextStyle: .subheadline)
            .scaledFont(for: .monospacedDigitSystemFont(ofSize: 15, weight: .semibold))
        label.adjustsFontForContentSizeCategory = true
        bubble.addSubview(label)
        addSubview(bubble)
        addSubview(handle)
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    /// Shows the pill, and hides it once nothing has called this for a while.
    func poke() {
        lastPoke = CACurrentMediaTime()
        guard alpha == 0 else { return }
        UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                       animations: { self.alpha = 1 }, completion: nil)
        hide(after: 1.5)
    }

    private func hide(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self else { return }
            let left = self.lastPoke + 1.5 - CACurrentMediaTime()
            if self.isDragging || left > 0.02 { return self.hide(after: max(left, 0.3)) }
            UIView.animate(withDuration: 0.3, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: { self.alpha = 0 }, completion: nil)
        }
    }

    func setLabel(_ text: String) {
        guard text != label.text else { return }
        label.text = text
        placeHandle()
        // Sizes change with every row. Faster than this the ticks blur into a buzz.
        let now = CACurrentMediaTime()
        if isDragging, now - lastHaptic > 0.05 {
            lastHaptic = now
            haptic.selectionChanged()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeHandle()
    }

    private var travel: CGFloat { max(1, bounds.height - Self.handleSize.height) }

    private func placeHandle() {
        let size = Self.handleSize
        handle.frame = CGRect(x: bounds.width - size.width, y: min(max(fraction, 0), 1) * travel,
                              width: size.width, height: size.height)
        arrows.frame = handle.bounds
        let text = label.intrinsicContentSize
        let bubbleSize = CGSize(width: text.width + 28, height: text.height + 16)
        bubble.frame = CGRect(x: handle.frame.minX - bubbleSize.width - 14, y: handle.frame.midY - bubbleSize.height / 2,
                              width: bubbleSize.width, height: bubbleSize.height)
        bubble.layer.cornerRadius = bubbleSize.height / 2
        label.frame = bubble.bounds
    }

    /// Only the visible pill takes touches. The rest of the strip belongs to the grid.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        alpha > 0 && handle.frame.insetBy(dx: -14, dy: -10).contains(point)
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        isDragging = true
        grip = touch.location(in: self).y - handle.frame.minY
        haptic.prepare()
        setActive(true)
        onDrag?(fraction)
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        fraction = min(max((touch.location(in: self).y - grip) / travel, 0), 1)
        onDrag?(fraction)
        haptic.prepare()
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) { finish() }

    override func cancelTracking(with event: UIEvent?) { finish() }

    private func finish() {
        guard isDragging else { return }
        isDragging = false
        lastPoke = CACurrentMediaTime()
        setActive(false)
        onDragEnd?()
    }

    private func setActive(_ isActive: Bool) {
        UIView.animate(withDuration: 0.15) {
            self.bubble.alpha = isActive ? 1 : 0
            self.handle.backgroundColor = isActive ? .heftTint : .secondarySystemBackground
            self.arrows.tintColor = isActive ? .systemBackground : .secondaryLabel
        }
    }
}

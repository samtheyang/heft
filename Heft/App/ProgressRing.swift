import UIKit

/// A small circle that fills clockwise. Two shape layers, no drawing code.
final class ProgressRing: UIView {
    var progress: Double = 0 {
        didSet { fill.strokeEnd = CGFloat(max(0.03, progress)) }
    }

    private let track = CAShapeLayer()
    private let fill = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        for (shape, alpha) in [(track, CGFloat(0.35)), (fill, CGFloat(1))] {
            shape.fillColor = nil
            shape.strokeColor = UIColor.white.withAlphaComponent(alpha).cgColor
            shape.lineWidth = 2.5
            shape.lineCap = .round
            layer.addSublayer(shape)
        }
        track.fillColor = UIColor.black.withAlphaComponent(0.45).cgColor
        fill.strokeEnd = 0.03
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let path = UIBezierPath(arcCenter: center, radius: min(bounds.width, bounds.height) / 2 - 1.5,
                                startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true).cgPath
        track.path = path
        fill.path = path
    }
}

import UIKit

/// Shows a page's `LoadState`: the iCloud download while it runs, or why it failed.
final class DownloadPill: UIView {
    var onRetry: (() -> Void)?
    private let ring = ProgressRing()
    private let label = UILabel()
    private let retry = UIButton(type: .system)
    private var isWanted = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        alpha = 0
        backgroundColor = UIColor(white: 0.12, alpha: 0.92)
        layer.cornerRadius = 22
        label.textColor = .white
        label.numberOfLines = 0
        label.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 13, weight: .medium))
        label.adjustsFontForContentSizeCategory = true
        var look = UIButton.Configuration.filled()
        look.title = "Retry"
        look.cornerStyle = .capsule
        look.buttonSize = .small
        look.baseBackgroundColor = .white
        look.baseForegroundColor = .black
        retry.configuration = look
        retry.setContentCompressionResistancePriority(.required, for: .horizontal)
        retry.addTarget(self, action: #selector(tapped), for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [ring, label, retry])
        row.alignment = .center
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        ring.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            ring.widthAnchor.constraint(equalToConstant: 26),
            ring.heightAnchor.constraint(equalToConstant: 26),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    /// `bytes` is the size of what is being downloaded, when that is known.
    func show(_ state: LoadState, bytes: Int64?) {
        switch state {
        case .opening, .ready:
            setWanted(false, after: 0)
        case .downloading(let progress):
            ring.isHidden = false
            retry.isHidden = true
            ring.progress = progress
            var detail = "\(Int(progress * 100))%"
            if let bytes = bytes {
                detail += " · \(Labels.bytes(Int64(Double(bytes) * progress))) of \(Labels.bytes(bytes))"
            }
            label.text = "Downloading from iCloud\n\(detail)"
            // A quick download is over before this shows, so it never flashes.
            setWanted(true, after: 0.15)
        case .failed(let reason):
            ring.isHidden = true
            retry.isHidden = false
            label.text = reason
            setWanted(true, after: 0)
        }
    }

    private func setWanted(_ wanted: Bool, after delay: TimeInterval) {
        guard wanted != isWanted else { return }
        isWanted = wanted
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.isWanted == wanted else { return }
            UIView.animate(withDuration: 0.2) { self.alpha = wanted ? 1 : 0 }
        }
    }

    @objc private func tapped() { onRetry?() }
}

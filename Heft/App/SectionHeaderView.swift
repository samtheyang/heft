import UIKit

/// A group's title and totals, with a circle that picks the whole group.
final class SectionHeaderView: UICollectionReusableView {
    static let reuseID = "SectionHeaderView"

    /// Room for both lines at the current text size.
    static var height: CGFloat {
        (UIFont.preferredFont(forTextStyle: .title2).lineHeight
            + UIFont.preferredFont(forTextStyle: .footnote).lineHeight + 24).rounded(.up)
    }

    var onTick: (() -> Void)?
    private let title = UILabel()
    private let subtitle = UILabel()
    private let tick = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = .preferredFont(forTextStyle: .title2)
        subtitle.font = .preferredFont(forTextStyle: .footnote)
        subtitle.textColor = .secondaryLabel
        for label in [title, subtitle] { label.adjustsFontForContentSizeCategory = true }
        title.accessibilityTraits = .header
        tick.addTarget(self, action: #selector(tapped), for: .touchUpInside)

        let text = UIStackView(arrangedSubviews: [title, subtitle])
        text.axis = .vertical
        for view in [text, tick] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        tick.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 14),
            text.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            text.trailingAnchor.constraint(lessThanOrEqualTo: tick.leadingAnchor, constant: -8),
            tick.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -4),
            tick.centerYAnchor.constraint(equalTo: text.centerYAnchor),
            tick.widthAnchor.constraint(equalToConstant: 44),
            tick.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    func configure(_ section: Timeline.Section, isPicked: Bool) {
        title.text = Labels.title(section.key)
        let count = Labels.count(section.range.count)
        subtitle.text = section.bytes > 0 ? "\(count) · \(Labels.bytes(section.bytes))" : count
        setPicked(isPicked)
    }

    func setPicked(_ isPicked: Bool) {
        let font = UIImage.SymbolConfiguration(textStyle: .title3)
        tick.setImage(UIImage(systemName: isPicked ? "checkmark.circle.fill" : "checkmark.circle",
                              withConfiguration: font), for: .normal)
        tick.tintColor = isPicked ? .heftTint : .secondaryLabel
        tick.accessibilityLabel = "\(isPicked ? "Deselect" : "Select") all in \(title.text ?? "group")"
    }

    @objc private func tapped() { onTick?() }
}

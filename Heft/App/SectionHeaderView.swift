import UIKit

/// A group's title and totals. Tapping it hides or shows the group's items, and a circle picks all of them.
final class SectionHeaderView: UICollectionReusableView {
    static let reuseID = "SectionHeaderView"

    /// Room for both lines at the current text size.
    static var height: CGFloat {
        (UIFont.preferredFont(forTextStyle: .title2).lineHeight
            + UIFont.preferredFont(forTextStyle: .footnote).lineHeight + 24).rounded(.up)
    }

    var onToggle: (() -> Void)?
    var onTick: (() -> Void)?
    private let toggle = PressControl()
    private let title = UILabel()
    private let subtitle = UILabel()
    /// Points down while the items show, and to the right while they are hidden.
    private let chevron = UIImageView()
    private let tick = UIButton(type: .system)
    private static let turned = CGAffineTransform(rotationAngle: -.pi / 2)

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = .preferredFont(forTextStyle: .title2)
        subtitle.font = .preferredFont(forTextStyle: .footnote)
        subtitle.textColor = .secondaryLabel
        for label in [title, subtitle] { label.adjustsFontForContentSizeCategory = true }
        chevron.image = UIImage(systemName: "chevron.down",
                                withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium))
        chevron.tintColor = .secondaryLabel
        chevron.contentMode = .center
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        toggle.isAccessibilityElement = true
        toggle.accessibilityTraits = [.button, .header]
        toggle.addTarget(self, action: #selector(toggled), for: .touchUpInside)
        tick.addTarget(self, action: #selector(ticked), for: .touchUpInside)

        let line = UIStackView(arrangedSubviews: [title, chevron])
        line.alignment = .center
        line.spacing = 6
        let text = UIStackView(arrangedSubviews: [line, subtitle])
        text.axis = .vertical
        text.alignment = .leading
        text.isUserInteractionEnabled = false
        toggle.addSubview(text)
        for view in [text, toggle, tick] as [UIView] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(toggle)
        addSubview(tick)
        tick.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            toggle.topAnchor.constraint(equalTo: topAnchor),
            toggle.bottomAnchor.constraint(equalTo: bottomAnchor),
            toggle.leadingAnchor.constraint(equalTo: leadingAnchor),
            toggle.trailingAnchor.constraint(equalTo: tick.leadingAnchor),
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
        let name = Labels.title(section.key)
        let count = Labels.count(section.range.count)
        title.text = name
        subtitle.text = section.bytes > 0 ? "\(count) · \(Labels.bytes(section.bytes))" : count
        chevron.transform = section.isHidden ? Self.turned : .identity
        toggle.accessibilityLabel = section.bytes > 0 ? "\(name), \(count), \(Labels.bytes(section.bytes))" : "\(name), \(count)"
        toggle.accessibilityValue = section.isHidden ? "Hidden" : "Shown"
        setPicked(isPicked)
    }

    func setPicked(_ isPicked: Bool) {
        let font = UIImage.SymbolConfiguration(textStyle: .title3)
        tick.setImage(UIImage(systemName: isPicked ? "checkmark.circle.fill" : "checkmark.circle",
                              withConfiguration: font), for: .normal)
        tick.tintColor = isPicked ? .heftTint : .secondaryLabel
        tick.accessibilityLabel = "\(isPicked ? "Deselect" : "Select") all in \(title.text ?? "group")"
    }

    /// Call after configuring for the new state. The grid has replaced this view, so it plays the turn from
    /// the old state again, and VoiceOver has to be told where its cursor was.
    func animateToggle() {
        let end = chevron.transform
        chevron.transform = end.isIdentity ? Self.turned : .identity
        UIView.animate(withDuration: 0.2) { self.chevron.transform = end }
        UIAccessibility.post(notification: .layoutChanged, argument: toggle)
    }

    @objc private func toggled() { onToggle?() }

    @objc private func ticked() { onTick?() }
}

/// A control that dims its content while pressed.
private final class PressControl: UIControl {
    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.5 : 1 }
    }
}

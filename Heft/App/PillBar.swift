import UIKit

/// A row of menus and buttons under the title, with a hairline of progress while sizes are read.
class PillBar: UIView {
    private let line = UIProgressView(progressViewStyle: .bar)

    init(_ pills: [UIButton]) {
        super.init(frame: .zero)
        backgroundColor = .systemBackground
        let row = UIStackView(arrangedSubviews: pills)
        row.spacing = 8
        // Large text sizes can make the row wider than the screen.
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        // Tapping the status bar scrolls to the top only while one scroll view claims it.
        scroll.scrollsToTop = false
        scroll.contentInset = UIEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        scroll.addSubview(row)
        for view in [scroll, row, line] as [UIView] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(scroll)
        addSubview(line)
        line.alpha = 0
        line.trackTintColor = .clear
        for pill in pills {
            pill.maximumContentSizeCategory = .accessibilityLarge
            // As wide as its one line of text, no wider and no narrower. The row scrolls when it does not fit.
            pill.setContentHuggingPriority(.required, for: .horizontal)
            pill.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            scroll.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    func showProgress(_ progress: Library.ScanProgress?) {
        if let progress = progress, progress.total > 0 {
            line.setProgress(Float(progress.done) / Float(progress.total), animated: line.alpha > 0)
        }
        line.alpha = progress == nil ? 0 : 1
    }
}

extension UIButton {
    func showPill(_ title: String, _ symbol: String, isOn: Bool) {
        var look: UIButton.Configuration = isOn ? .tinted() : .gray()
        look.title = title
        look.titleLineBreakMode = .byTruncatingTail
        look.image = UIImage(systemName: symbol)
        look.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .small)
        look.imagePadding = 5
        look.cornerStyle = .capsule
        look.buttonSize = .small
        configuration = look
        showsMenuAsPrimaryAction = menu != nil
    }
}

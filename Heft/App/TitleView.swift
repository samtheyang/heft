import UIKit

/// A screen's name and totals, held to the left of the navigation bar.
final class TitleView: UIView {
    let title = UILabel()
    let subtitle = UILabel()
    private var fillsBar = true

    init(_ name: String) {
        super.init(frame: .zero)
        title.text = name
        title.font = .systemFont(ofSize: 20, weight: .bold)
        subtitle.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 12, weight: .regular))
        subtitle.adjustsFontForContentSizeCategory = true
        subtitle.textColor = .secondaryLabel
        // The bar cannot grow with the text.
        maximumContentSizeCategory = .extraLarge
        let stack = UIStackView(arrangedSubviews: [title, subtitle])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    /// Asks for all the room there is. The bar would otherwise center a view this small.
    override var intrinsicContentSize: CGSize { fillsBar ? UIView.layoutFittingExpandedSize : super.intrinsicContentSize }

    /// From iPadOS 18 the tab bar floats over the middle of the navigation bar, which leaves no room for a
    /// title there. An iPad shows it as the first button on the left, so it can never end up underneath.
    func install(in item: UINavigationItem, isPad: Bool) {
        let look = UINavigationBarAppearance()
        look.configureWithOpaqueBackground()
        look.backgroundColor = .systemBackground
        look.shadowColor = .clear
        item.standardAppearance = look
        item.scrollEdgeAppearance = look
        item.compactAppearance = look
        guard isPad else { return item.titleView = self }
        fillsBar = false
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(lessThanOrEqualToConstant: 260),
            heightAnchor.constraint(equalToConstant: 44),
        ])
        let button = UIBarButtonItem(customView: self)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { button.hidesSharedBackground = true }
        #endif
        item.leftItemsSupplementBackButton = true
        item.leftBarButtonItem = button
    }

    /// Reading sizes takes a while the first time, and totals are not worth showing before it is done.
    func show(_ progress: Library.ScanProgress?, otherwise text: String?) {
        subtitle.text = progress.map { "Reading sizes, \($0.done.formatted()) of \($0.total.formatted())" } ?? text
    }
}

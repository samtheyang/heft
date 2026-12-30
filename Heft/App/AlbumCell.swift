import UIKit

/// An album's cover with its name and totals below. The cover is square and as wide as the cell.
final class AlbumCell: UICollectionViewCell, LoadingCell {
    static let reuseID = "AlbumCell"
    private static let gap: CGFloat = 6
    private static var nameFont: UIFont {
        UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
    }
    private static var detailFont: UIFont { .preferredFont(forTextStyle: .footnote) }

    /// Room below the cover for both lines at the current text size.
    static var textHeight: CGFloat { (gap + nameFont.lineHeight + detailFont.lineHeight + 2).rounded(.up) }

    /// The cover's running load, or nil when there is none.
    var token: Thumbnails.Token?

    private let cover = UIImageView()
    /// Stands in for the cover of an empty album.
    private let symbol = UIImageView()
    private let name = UILabel()
    private let detail = UILabel()
    private let tick = UIImageView()
    private var isDimmed = false
    /// "12 items · 34 MB", and the size alone for a cell that is too narrow for both.
    private var totals = (long: "", short: "")
    /// A zoom draws the whole cell larger or smaller. Everything but the cover is enlarged by this to undo it.
    private var undo: CGFloat = 1

    override init(frame: CGRect) {
        super.init(frame: frame)
        cover.contentMode = .scaleAspectFill
        cover.clipsToBounds = true
        cover.backgroundColor = .secondarySystemBackground
        cover.layer.cornerRadius = 12
        cover.layer.cornerCurve = .continuous
        symbol.image = UIImage(systemName: "photo.on.rectangle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 28))
        symbol.tintColor = .tertiaryLabel
        symbol.contentMode = .center
        name.font = Self.nameFont
        detail.font = Self.detailFont
        detail.textColor = .secondaryLabel
        for label in [name, detail] {
            label.adjustsFontForContentSizeCategory = true
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.8
        }
        tick.contentMode = .center
        for view in [cover, symbol, name, detail, tick] as [UIView] { contentView.addSubview(view) }
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    override var isHighlighted: Bool {
        didSet { updateAlpha() }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        stopLoading()
        cover.image = nil
    }

    func stopLoading() {
        token?.cancel()
        token = nil
    }

    func configure(_ album: Album) {
        let count = Labels.count(album.members.count)
        let size = album.bytes > 0 ? Labels.bytes(album.bytes) : nil
        name.text = album.title
        totals = (size.map { "\(count) · \($0)" } ?? count, size ?? count)
        setNeedsLayout()
        symbol.isHidden = album.cover != nil
        accessibilityLabel = [album.title, count, size].compactMap { $0 }.joined(separator: ", ")
    }

    /// `isPicked` is nil unless the user is picking albums. Then one that cannot be picked is dimmed.
    func showPicking(canPick: Bool, isPicked: Bool?) {
        isDimmed = isPicked != nil && !canPick
        tick.isHidden = isPicked == nil || !canPick
        tick.image = isPicked == true ? MediaCell.ticked : MediaCell.unticked
        tick.tintColor = isPicked == true ? .heftTint : .white
        accessibilityTraits = isDimmed ? [.button, .notEnabled] : isPicked == true ? [.button, .selected] : .button
        updateAlpha()
    }

    func show(_ event: Thumbnails.Event) {
        if case .image(let image) = event { cover.image = image }
    }

    private func updateAlpha() { contentView.alpha = isDimmed ? 0.35 : isHighlighted ? 0.6 : 1 }

    override func apply(_ layoutAttributes: UICollectionViewLayoutAttributes) {
        super.apply(layoutAttributes)
        let next = (layoutAttributes as? GridCellAttributes)?.undo ?? 1
        guard next != undo else { return }
        undo = next
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = contentView.bounds.width, width = side / undo
        cover.frame = CGRect(x: 0, y: 0, width: side, height: side)
        cover.layer.cornerRadius = 12 * undo
        place(symbol, CGRect(x: 0, y: 0, width: width, height: width))
        let nameHeight = name.font.lineHeight.rounded(.up), detailHeight = detail.font.lineHeight.rounded(.up)
        place(name, CGRect(x: 0, y: width + Self.gap, width: width, height: nameHeight))
        place(detail, CGRect(x: 0, y: width + Self.gap + nameHeight, width: width, height: detailHeight))
        place(tick, CGRect(x: 6, y: 6, width: 26, height: 26))
        let long = (totals.long as NSString).size(withAttributes: [.font: Self.detailFont]).width
        // iOS starts to cut text off before it has shrunk it all the way.
        let text = long * 0.9 <= width ? totals.long : totals.short
        if detail.text != text { detail.text = text }
    }

    /// `frame` is in points on the screen.
    private func place(_ view: UIView, _ frame: CGRect) {
        view.bounds = CGRect(origin: .zero, size: frame.size)
        view.center = CGPoint(x: frame.midX * undo, y: frame.midY * undo)
        view.transform = CGAffineTransform(scaleX: undo, y: undo)
    }
}

/// "My Albums" or "From iOS".
final class AlbumHeaderView: UICollectionReusableView {
    static let reuseID = "AlbumHeaderView"
    static var height: CGFloat { (UIFont.preferredFont(forTextStyle: .title2).lineHeight + 20).rounded(.up) }

    let title = UILabel()
    var margin: CGFloat = 16 { didSet { leading.constant = margin } }
    private lazy var leading = title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margin)

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = .preferredFont(forTextStyle: .title2)
        title.adjustsFontForContentSizeCategory = true
        title.accessibilityTraits = .header
        title.translatesAutoresizingMaskIntoConstraints = false
        addSubview(title)
        NSLayoutConstraint.activate([
            leading,
            title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            title.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }
}

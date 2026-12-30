import UIKit

/// One thumbnail. Everything is laid out by hand and nothing is masked, blurred or shadowed.
final class MediaCell: UICollectionViewCell, LoadingCell {
    static let reuseID = "MediaCell"

    let thumbnailView = UIImageView()
    /// The running load, or nil when this cell has not asked for its image.
    var token: Thumbnails.Token?
    private(set) var item: MediaItem?
    var isPicking = false {
        didSet { if isPicking != oldValue { updatePicked() } }
    }

    override var isSelected: Bool {
        didSet { if isSelected != oldValue { updatePicked() } }
    }

    private let kindBadge = Badge()
    private let sizeBadge = Badge()
    private let favoriteBadge = Badge()
    private let tick = UIImageView()
    private let ring = ProgressRing()

    private static let badgeFont = UIImage.SymbolConfiguration(pointSize: 9, weight: .bold)
    private static let play = UIImage(systemName: "play.fill", withConfiguration: badgeFont)
    private static let live = UIImage(systemName: "livephoto", withConfiguration: badgeFont)
    private static let heart = UIImage(systemName: "heart.fill", withConfiguration: badgeFont)
    private static let tickFont = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
    static let unticked = UIImage(systemName: "circle", withConfiguration: tickFont)
    static let ticked = UIImage(systemName: "checkmark.circle.fill", withConfiguration: tickFont)

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.isOpaque = true
        contentView.backgroundColor = .tertiarySystemBackground
        thumbnailView.contentMode = .scaleAspectFill
        thumbnailView.clipsToBounds = true
        thumbnailView.isOpaque = true
        thumbnailView.backgroundColor = .secondarySystemBackground
        ring.isHidden = true
        tick.isHidden = true
        tick.contentMode = .center
        for view in [thumbnailView, kindBadge, sizeBadge, favoriteBadge, ring, tick] as [UIView] {
            contentView.addSubview(view)
        }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    override func prepareForReuse() {
        super.prepareForReuse()
        stopLoading()
        thumbnailView.image = nil
    }

    func stopLoading() {
        token?.cancel()
        token = nil
        ring.isHidden = true
    }

    func configure(_ item: MediaItem, showsSize: Bool) {
        self.item = item
        if item.kind == .video {
            kindBadge.set(icon: Self.play, text: Labels.length(item.duration))
        } else {
            kindBadge.set(icon: item.isLive ? Self.live : nil, text: nil)
        }
        sizeBadge.set(icon: nil, text: showsSize ? item.bytes.map(Labels.bytes) : nil)
        favoriteBadge.set(icon: item.isFavorite ? Self.heart : nil, text: nil)
        setNeedsLayout()
    }

    func show(_ event: Thumbnails.Event) {
        switch event {
        case .image(let image):
            thumbnailView.image = image
        case .downloading(let progress):
            ring.progress = progress
            if ring.isHidden {
                ring.isHidden = false
                favoriteBadge.isHidden = true
            }
        case .settled:
            guard !ring.isHidden else { return }
            ring.isHidden = true
            setNeedsLayout()
        }
    }

    private func updatePicked() {
        tick.isHidden = !isPicking
        tick.image = isSelected ? Self.ticked : Self.unticked
        tick.tintColor = isSelected ? .heftTint : .white
        accessibilityTraits = isPicking && isSelected ? [.button, .selected] : .button
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset: CGFloat = isPicking && isSelected ? min(10, bounds.width * 0.1) : 0
        thumbnailView.frame = contentView.bounds.insetBy(dx: inset, dy: inset)
        let edge: CGFloat = 4
        let right = bounds.width - edge, bottom = bounds.height - edge
        for badge in [kindBadge, sizeBadge, favoriteBadge] {
            // A badge that does not fit a small cell is left out rather than cut.
            badge.isHidden = badge.isEmpty || badge.fit.width > bounds.width - edge * 2
        }
        if !ring.isHidden { favoriteBadge.isHidden = true }
        kindBadge.frame = CGRect(origin: CGPoint(x: right - kindBadge.fit.width, y: edge), size: kindBadge.fit)
        sizeBadge.frame = CGRect(origin: CGPoint(x: edge, y: bottom - sizeBadge.fit.height), size: sizeBadge.fit)
        favoriteBadge.frame = CGRect(origin: CGPoint(x: right - favoriteBadge.fit.width, y: bottom - favoriteBadge.fit.height),
                                     size: favoriteBadge.fit)
        ring.frame = CGRect(x: right - 18, y: bottom - 18, width: 18, height: 18)
        tick.frame = CGRect(x: 2, y: 2, width: 26, height: 26)
    }

    // MARK: VoiceOver

    private static let spokenDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        return formatter
    }()
    private static let spokenLength: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    /// Made when VoiceOver asks, so scrolling never pays for it.
    override var accessibilityLabel: String? {
        get {
            guard let item = item else { return nil }
            let parts: [String?] = [
                item.kind == .video ? "Video" : "Photo",
                item.created.map(Self.spokenDate.string(from:)) ?? "No date",
                item.kind == .video ? Self.spokenLength.string(from: item.duration) : nil,
                item.bytes.map(Labels.bytes) ?? "Size not read yet",
                item.isFavorite ? "Favorite" : nil,
            ]
            return parts.compactMap { $0 }.joined(separator: ", ")
        }
        set {}
    }
}

/// White text or a glyph on a dark pill. The pill is this view's own layer, with no mask.
final class Badge: UIView {
    private(set) var fit = CGSize.zero
    private(set) var isEmpty = true
    private let icon = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = UIColor.black.withAlphaComponent(0.5)
        icon.tintColor = .white
        icon.contentMode = .center
        label.textColor = .white
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        addSubview(icon)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    func set(icon image: UIImage?, text: String?) {
        icon.image = image
        label.text = text
        isEmpty = image == nil && text == nil
        guard !isEmpty else { return fit = .zero }
        let imageWidth = image?.size.width ?? 0
        let textWidth = text == nil ? 0 : label.intrinsicContentSize.width
        let gap: CGFloat = image != nil && text != nil ? 3 : 0
        fit = CGSize(width: (imageWidth + gap + textWidth + 10).rounded(.up), height: 17)
        icon.frame = CGRect(x: 5, y: 0, width: imageWidth, height: fit.height)
        label.frame = CGRect(x: 5 + imageWidth + gap, y: 0, width: textWidth, height: fit.height)
        layer.cornerRadius = fit.height / 2
    }
}

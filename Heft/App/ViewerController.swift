import Photos
import UIKit

protocol ViewerHost: AnyObject {
    /// Scrolls the item into view and returns the view that shows it.
    @discardableResult func revealInGrid(_ flat: Int) -> UIView?
    func viewerDidClose()
}

/// Full screen pages over one snapshot. It keeps that snapshot until it closes, so a library
/// change never moves the item the user is looking at.
final class ViewerController: UIViewController {
    weak var host: ViewerHost?

    private let library: Library
    private let thumbnails: Thumbnails
    private let thumbnailSide: Int
    private let snapshot: Snapshot
    private var flat: Int
    private var deleted = Set<Int>()
    /// The snapshot's assets still say what they said when it was made.
    private var favorites: [Int: Bool] = [:]
    private var isChromeHidden = false
    /// Swiping up for the facts.
    private weak var lift: UIPanGestureRecognizer?

    private let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal,
                                             options: [.interPageSpacing: 16])
    private let topBar = UIView()
    private let bottomBar = UIView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let shareButton = UIButton(type: .system)
    private let favoriteButton = UIButton(type: .system)
    private let infoButton = UIButton(type: .system)
    private let deleteButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)

    private var page: MediaPage? { pager.viewControllers?.first as? MediaPage }
    private var item: MediaItem { snapshot.timeline[flat] }
    private var isFavorite: Bool { favorites[flat] ?? item.isFavorite }

    /// The item to land on in the grid, or nil when it was deleted.
    var gridFlat: Int? { deleted.contains(flat) ? nil : flat }
    var canDragAway: Bool { page.map { !$0.refusesDismiss } ?? true }
    /// Where the current photo or video is, in this view's coordinates.
    var mediaRect: CGRect? {
        guard let page = page, !page.fittedRect.isEmpty else { return nil }
        return view.convert(page.fittedRect, from: page.view)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    init(library: Library, thumbnails: Thumbnails, thumbnailSide: Int, snapshot: Snapshot, flat: Int) {
        self.library = library
        self.thumbnails = thumbnails
        self.thumbnailSide = thumbnailSide
        self.snapshot = snapshot
        self.flat = flat
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .dark
        modalPresentationCapturesStatusBarAppearance = true
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    override var prefersStatusBarHidden: Bool { isChromeHidden }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var prefersHomeIndicatorAutoHidden: Bool { isChromeHidden }

    // MARK: Setup

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        pager.dataSource = self
        pager.delegate = self
        addChild(pager)
        pager.view.frame = view.bounds
        pager.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(pager.view)
        pager.didMove(toParent: self)
        setUpTopBar()
        setUpBottomBar()
        let lift = UIPanGestureRecognizer(target: self, action: #selector(swipedUp(_:)))
        lift.maximumNumberOfTouches = 1
        lift.delegate = self
        view.addGestureRecognizer(lift)
        self.lift = lift
        if #available(iOS 18.0, *) {
            // The zoom transition brings its own drag to dismiss.
        } else {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
            pan.delegate = self
            view.addGestureRecognizer(pan)
        }
        show(flat, direction: .forward, animated: false)
    }

    private func setUpTopBar() {
        let back = UIButton(type: .system)
        back.setImage(UIImage(systemName: "chevron.left", withConfiguration: UIImage.SymbolConfiguration(textStyle: .title3)),
                      for: .normal)
        back.tintColor = .white
        back.accessibilityLabel = "Back"
        back.addTarget(self, action: #selector(close), for: .touchUpInside)
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        subtitleLabel.font = .preferredFont(forTextStyle: .footnote)
        titleLabel.textColor = .white
        subtitleLabel.textColor = UIColor(white: 1, alpha: 0.7)
        for label in [titleLabel, subtitleLabel] { label.adjustsFontForContentSizeCategory = true }
        let text = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        text.axis = .vertical
        let photos = UIButton(type: .system)
        photos.setImage(UIImage(systemName: "arrow.up.forward.app", withConfiguration: UIImage.SymbolConfiguration(textStyle: .title3)),
                        for: .normal)
        photos.tintColor = .white
        photos.accessibilityLabel = "Open in Photos"
        photos.addTarget(self, action: #selector(openInPhotos), for: .touchUpInside)
        // Photos shows shared albums apart from the library, and no link leads to an item in one.
        photos.isHidden = library.source == .shared
        let row = UIStackView(arrangedSubviews: [back, text, photos])
        row.alignment = .center
        row.spacing = 4
        add(row, to: topBar)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            back.widthAnchor.constraint(equalToConstant: 44),
            back.heightAnchor.constraint(equalToConstant: 44),
            photos.widthAnchor.constraint(equalToConstant: 44),
            photos.heightAnchor.constraint(equalToConstant: 44),
            topBar.topAnchor.constraint(equalTo: view.topAnchor),
            row.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: topBar.bottomAnchor, constant: -6),
            row.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -4),
        ])
    }

    private func setUpBottomBar() {
        let buttons: [(UIButton, String, String, Selector?)] = [
            (shareButton, "square.and.arrow.up", "Share", #selector(share)),
            (favoriteButton, "heart", "Favorite", #selector(toggleFavorite)),
            (infoButton, "info.circle", "Info", #selector(showInfo)),
            (moreButton, "ellipsis.circle", "More", nil),
            (deleteButton, "trash", "Delete", #selector(deleteItem)),
        ]
        for (button, symbol, name, action) in buttons {
            button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .title3)),
                            for: .normal)
            button.tintColor = .white
            button.accessibilityLabel = name
            if let action = action { button.addTarget(self, action: action, for: .touchUpInside) }
        }
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] in $0(self?.moreActions() ?? []) }])
        // A photo in a shared album is not the user's alone. It has no heart and is in no other album.
        favoriteButton.isHidden = library.source == .shared
        moreButton.isHidden = library.source == .shared
        deleteButton.isHidden = library.source == .shared && !canRemove
        let row = UIStackView(arrangedSubviews: buttons.map { $0.0 })
        row.distribution = .fillEqually
        add(row, to: bottomBar)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            bottomBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            row.topAnchor.constraint(equalTo: bottomBar.topAnchor),
            row.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            row.heightAnchor.constraint(equalToConstant: 48),
            row.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
        ])
    }

    private func add(_ row: UIStackView, to bar: UIView) {
        bar.backgroundColor = UIColor(white: 0, alpha: 0.6)
        bar.translatesAutoresizingMaskIntoConstraints = false
        row.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        bar.addSubview(row)
        bar.leadingAnchor.constraint(equalTo: view.leadingAnchor).isActive = true
        bar.trailingAnchor.constraint(equalTo: view.trailingAnchor).isActive = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Pages place their controls inside the safe area, which this makes stop at the bars.
        // It stays the same while the bars are hidden, so the controls never move.
        let insets = UIEdgeInsets(top: max(0, topBar.frame.height - view.safeAreaInsets.top), left: 0,
                                  bottom: max(0, bottomBar.frame.height - view.safeAreaInsets.bottom), right: 0)
        if pager.additionalSafeAreaInsets != insets { pager.additionalSafeAreaInsets = insets }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed { host?.viewerDidClose() }
    }

    // MARK: Pages

    private func show(_ flat: Int, direction: UIPageViewController.NavigationDirection, animated: Bool) {
        let page = makePage(flat)
        pager.setViewControllers([page], direction: direction, animated: animated, completion: { [weak self] _ in
            guard animated else { return }
            // An animated change leaves the old page cached as the neighbour, so a swipe back would
            // show the deleted item. Setting the page again without animation clears that.
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.page === page else { return }
                self.pager.setViewControllers([page], direction: direction, animated: false, completion: nil)
                page.settle()
            }
        })
        didSettle(on: page)
    }

    private func didSettle(on page: MediaPage) {
        flat = page.flat
        updateChrome()
        page.settle()
    }

    /// Loading the view starts a photo's load. A video only gets its thumbnail until it settles.
    private func makePage(_ flat: Int) -> MediaPage {
        let page: MediaPage = snapshot.timeline[flat].kind == .video
            ? VideoPage(snapshot: snapshot, flat: flat, thumbnails: thumbnails, thumbnailSide: thumbnailSide)
            : PhotoPage(snapshot: snapshot, flat: flat, thumbnails: thumbnails, thumbnailSide: thumbnailSide)
        page.onTap = { [weak self] in self?.toggleChrome() }
        page.neighbor = { [weak self] in self?.neighbor(of: $0, step: $1) }
        page.loadViewIfNeeded()
        page.setChromeHidden(isChromeHidden)
        return page
    }

    /// The nearest item in that direction that the grid shows and that is still there.
    private func neighbor(of flat: Int, step: Int) -> Int? {
        var next = snapshot.timeline.shownIndex(from: flat, step: step)
        while let candidate = next, deleted.contains(candidate) {
            next = snapshot.timeline.shownIndex(from: candidate, step: step)
        }
        return next
    }

    // MARK: Chrome

    private func updateChrome() {
        let item = self.item
        titleLabel.text = item.created.map { Self.dateFormatter.string(from: $0) } ?? "No date"
        let asset = snapshot.assets.asset(for: item)
        let parts: [String?] = [
            item.bytes.map { Labels.bytes($0) },
            asset.pixelWidth > 0 ? "\(asset.pixelWidth) × \(asset.pixelHeight)" : nil,
            item.kind == .video ? Labels.length(item.duration) : nil,
        ]
        subtitleLabel.text = parts.compactMap { $0 }.joined(separator: " · ")
        let symbol = UIImage(systemName: isFavorite ? "heart.fill" : "heart",
                             withConfiguration: UIImage.SymbolConfiguration(textStyle: .title3))
        favoriteButton.setImage(symbol, for: .normal)
        favoriteButton.accessibilityLabel = isFavorite ? "Remove from favorites" : "Favorite"
    }

    private func toggleChrome() {
        isChromeHidden.toggle()
        UIView.animate(withDuration: 0.2) {
            self.setBarsAlpha(self.isChromeHidden ? 0 : 1)
            self.page?.setChromeHidden(self.isChromeHidden)
            self.setNeedsStatusBarAppearanceUpdate()
            self.setNeedsUpdateOfHomeIndicatorAutoHidden()
        }
    }

    private func setBarsAlpha(_ alpha: CGFloat) {
        topBar.alpha = alpha
        bottomBar.alpha = alpha
    }

    // MARK: Closing

    @objc private func close() {
        if let flat = gridFlat { host?.revealInGrid(flat) }
        dismiss(animated: true, completion: nil)
    }

    /// Before iOS 18: the page follows the finger down while the grid shows through.
    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        let moved = pan.translation(in: view)
        let progress = min(1, max(0, moved.y / max(1, view.bounds.height * 0.6)))
        switch pan.state {
        case .began:
            if let flat = gridFlat { host?.revealInGrid(flat) }
        case .changed:
            let scale = 1 - progress * 0.4
            pager.view.transform = CGAffineTransform(translationX: moved.x, y: moved.y).scaledBy(x: scale, y: scale)
            view.backgroundColor = UIColor(white: 0, alpha: 1 - progress)
            if !isChromeHidden { setBarsAlpha(1 - min(1, progress * 4)) }
        case .ended where moved.y > 110 || pan.velocity(in: view).y > 900:
            UIView.animate(withDuration: 0.2, delay: 0, options: .curveEaseOut, animations: {
                self.pager.view.transform = self.pager.view.transform.translatedBy(x: 0, y: self.view.bounds.height * 0.4)
                self.pager.view.alpha = 0
                self.view.backgroundColor = .clear
            }, completion: { _ in self.dismiss(animated: false, completion: nil) })
        case .ended, .cancelled, .failed:
            UIView.animate(withDuration: 0.25) {
                self.pager.view.transform = .identity
                self.view.backgroundColor = .black
                self.setBarsAlpha(self.isChromeHidden ? 0 : 1)
            }
        default:
            break
        }
    }

    // MARK: Actions

    @objc private func share() {
        ShareExporter.share([item], in: snapshot, from: self, source: shareButton)
    }

    @objc private func toggleFavorite() {
        let flat = self.flat
        let wanted = !isFavorite
        favorites[flat] = wanted
        updateChrome()
        library.setFavorite(wanted, [item], in: snapshot) { [weak self] outcome in
            guard case .failed(let message) = outcome, let self = self else { return }
            self.favorites[flat] = !wanted
            self.updateChrome()
            self.showFailure("Could not change favorite", message)
        }
    }

    @objc private func openInPhotos() {
        guard let url = PhotosLink.url(for: snapshot.assets.asset(for: item)) else { return }
        UIApplication.shared.open(url, options: [:]) { [weak self] isOpen in
            if !isOpen { self?.showFailure("Could not open Photos", "iOS did not open the Photos app.") }
        }
    }

    @objc private func showInfo() {
        let info = InfoViewController(item: item, asset: snapshot.assets.asset(for: item))
        let sheet = UINavigationController(rootViewController: info)
        sheet.sheetPresentationController?.detents = [.medium(), .large()]
        sheet.sheetPresentationController?.prefersGrabberVisible = true
        present(sheet, animated: true, completion: nil)
    }

    /// Starts with the drag and does not wait for its end.
    @objc private func swipedUp(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began, presentedViewController == nil { showInfo() }
    }

    @objc private func deleteItem() {
        let flat = self.flat, item = self.item
        guard library.source == .shared else {
            return library.delete([item], in: snapshot) { [weak self] in self?.finish($0, flat, orSay: "Could not delete") }
        }
        confirmShared(SharedWarning.question(items: 1), "Delete 1 Item", from: deleteButton) { [weak self] in
            self?.remove(item, flat, orSay: "Could not delete")
        }
    }

    private func remove(_ item: MediaItem, _ flat: Int, orSay failure: String) {
        guard let album = snapshot.album else { return }
        library.remove([item], in: snapshot, from: album) { [weak self] in self?.finish($0, flat, orSay: failure) }
    }

    private func finish(_ outcome: Library.Outcome, _ flat: Int, orSay failure: String) {
        switch outcome {
        case .done: didDelete(flat)
        case .cancelled: break
        case .failed(let message): showFailure(failure, message)
        }
    }

    private var canRemove: Bool { library.allowsChanges && snapshot.album?.edits.contains(.remove) == true }

    private func moreActions() -> [UIMenuElement] {
        let item = self.item, flat = self.flat
        var actions = [UIAction(title: "Add to Album", image: UIImage(systemName: "rectangle.stack.badge.plus")) { [weak self] _ in
            guard let self = self else { return }
            AlbumPicker.show(for: [item], in: self.snapshot, of: self.library, thumbnails: self.thumbnails, from: self)
        }]
        if canRemove {
            actions.append(UIAction(title: "Remove from Album", image: UIImage(systemName: "rectangle.stack.badge.minus")) { [weak self] _ in
                self?.remove(item, flat, orSay: "Could not remove")
            })
        }
        return actions
    }

    private func didDelete(_ flat: Int) {
        deleted.insert(flat)
        guard flat == self.flat else { return }
        if let next = neighbor(of: flat, step: 1) {
            show(next, direction: .forward, animated: true)
        } else if let previous = neighbor(of: flat, step: -1) {
            show(previous, direction: .reverse, animated: true)
        } else {
            close()
        }
    }
}

extension ViewerController: UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerBefore viewController: UIViewController) -> UIViewController? {
        (viewController as? MediaPage).flatMap { neighbor(of: $0.flat, step: -1) }.map { makePage($0) }
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerAfter viewController: UIViewController) -> UIViewController? {
        (viewController as? MediaPage).flatMap { neighbor(of: $0.flat, step: 1) }.map { makePage($0) }
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            willTransitionTo pendingViewControllers: [UIViewController]) {
        // The chrome may have been hidden or shown since this page was made.
        for case let page as MediaPage in pendingViewControllers { page.setChromeHidden(isChromeHidden) }
    }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        if completed, let page = page { didSettle(on: page) }
    }
}

extension ViewerController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: view)
        return canDragAway && (pan === lift ? -velocity.y : velocity.y) > abs(velocity.x)
    }
}

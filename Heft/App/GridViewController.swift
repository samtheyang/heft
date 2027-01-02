import Photos
import PhotosUI
import UIKit

/// The library or one album as a grid.
final class GridViewController: UIViewController {
    /// Where something sat on screen, so a new layout can put it back there.
    private struct Spot {
        enum Anchor {
            case item(String)
            case header(GroupKey)
        }

        let anchor: Anchor
        let distance: CGFloat
    }

    private let library: Library
    private let thumbnails: Thumbnails
    private let feed: Feed
    private let layout = GridLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let bar: FilterBar
    private let titleView: TitleView
    private let scrubber = ScrubberView()
    private let stateView = StateView()
    private let pickedLabel = UILabel.selectionTotal()
    private lazy var shareButton = UIBarButtonItem(barButtonSystemItem: .action, target: self, action: #selector(sharePicked))
    private lazy var deleteButton = UIBarButtonItem(barButtonSystemItem: .trash, target: self, action: #selector(deletePicked))
    /// Everything else that can be done with the picked items. Its menu is made when it opens.
    private lazy var moreButton = UIBarButtonItem(title: nil, image: UIImage(systemName: "ellipsis.circle"), menu: UIMenu(children: [
        UIDeferredMenuElement.uncached { [weak self] in $0(self?.pickedActions() ?? []) },
    ]))
    private lazy var selectButton = UIBarButtonItem(title: "Select", style: .plain, target: self, action: #selector(beginPicking))
    private lazy var manageButton = UIBarButtonItem(title: "Manage", style: .plain, target: self, action: #selector(manageAccess))
    private lazy var cancelButton = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(endPicking))
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private lazy var zoom = GridZoom(grid: grid, layout: layout, limits: 2...(isPad ? 14 : 8)) { [weak self] in self?.setUp($0) }
    private lazy var sweeper = SweepPicker(grid, for: self)

    /// What the grid shows, with the hidden groups hidden.
    private var shown: Snapshot?
    /// The newest update that arrived while the grid was busy or off screen.
    private var pending: Feed.Update?
    private var hiddenGroups: HiddenGroups
    private var isOnScreen = false
    /// Nil unless the user is picking items.
    private var selection: Selection?
    private weak var viewer: ViewerController?
    /// The selection that the running sweep started from.
    private var beforeSweep: Selection?
    private var isFastLoadDue = false
    /// Hearts on screen are ahead of `shown.revision`, so the next snapshot may hold nothing new.
    private var hasNewHearts = false

    private static let columnsKey = "columns"
    private var isPad: Bool { traitCollection.userInterfaceIdiom == .pad }
    private var pixelSide: Int { pixelSide(in: grid) }
    private var topOffset: CGFloat { -grid.adjustedContentInset.top }
    private var bottomOffset: CGFloat {
        max(topOffset, layout.collectionViewContentSize.height + grid.adjustedContentInset.bottom - grid.bounds.height)
    }

    /// The lowest point of the content that is on screen and not under a bar.
    private var visibleBottom: CGFloat { grid.contentOffset.y + grid.bounds.height - grid.adjustedContentInset.bottom }

    init(library: Library, thumbnails: Thumbnails, scope: Feed.Scope, title: String) {
        self.library = library
        self.thumbnails = thumbnails
        feed = Feed(scope, of: library)
        bar = FilterBar(feed.arrangement)
        titleView = TitleView(title)
        hiddenGroups = HiddenGroups(key: scope == .library ? "hiddenGroups" : "hiddenAlbumGroups")
        super.init(nibName: nil, bundle: nil)
        feed.onUpdate = { [weak self] update in
            self?.pending = update
            self?.applyIfIdle()
        }
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    // MARK: Setup

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let saved = UserDefaults.standard.integer(forKey: Self.columnsKey)
        layout.columns = saved > 0 ? saved : (isPad ? 7 : 4)
        setUpBars()
        setUpGrid()
        setUpConstraints()
        updateStatus()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        isOnScreen = true
        // Updates that waited need the grid's real width.
        view.layoutIfNeeded()
        applyIfIdle()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Nothing may leave this screen with the tab bar still away.
        if isMovingFromParent { endPicking() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isOnScreen = false
        zoom.end()
    }

    private func setUpBars() {
        titleView.install(in: navigationItem, isPad: isPad)
        bar.onChange = { [weak self] in self?.feed.arrangement = $0 }
        bar.onHideGroups = { [weak self] in self?.setAllGroups(isHidden: $0) }
        deleteButton.tintColor = .systemRed
        moreButton.accessibilityLabel = "More"
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(heartsChanged(_:)), name: Library.favoritesDidChange, object: library)
        center.addObserver(self, selector: #selector(updateStatus), name: Library.statusDidChange, object: library)
        center.addObserver(self, selector: #selector(textSizeChanged),
                           name: UIContentSizeCategory.didChangeNotification, object: nil)
    }

    private func setUpGrid() {
        grid.backgroundColor = .systemBackground
        setUp(grid)
        grid.prefetchDataSource = self
        grid.alwaysBounceVertical = true
        grid.showsVerticalScrollIndicator = false
        grid.allowsMultipleSelectionDuringEditing = true
        zoom.onChange = { [weak self] in self?.setColumns($0, offset: $1) }
        zoom.onEnd = { [weak self] in self?.applyIfIdle() }
        // The grid is no longer a direct child, so bars that react to scrolling have to be told about it.
        setContentScrollView(grid)
        _ = sweeper
        scrubber.onDrag = { [weak self] in self?.scrub(to: $0) }
        scrubber.onDragEnd = { [weak self] in
            self?.loadVisible()
            self?.applyIfIdle()
        }
    }

    /// The grid and the spares that a zoom draws are filled the same way.
    private func setUp(_ view: UICollectionView) {
        view.dataSource = self
        view.delegate = self
        view.register(MediaCell.self, forCellWithReuseIdentifier: MediaCell.reuseID)
        view.register(SectionHeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                      withReuseIdentifier: SectionHeaderView.reuseID)
    }

    private func setUpConstraints() {
        for item in [zoom.stage, bar, scrubber, stateView] as [UIView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: safe.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            zoom.stage.topAnchor.constraint(equalTo: bar.bottomAnchor),
            zoom.stage.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            zoom.stage.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            zoom.stage.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrubber.topAnchor.constraint(equalTo: zoom.stage.topAnchor, constant: 8),
            scrubber.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scrubber.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8),
            scrubber.widthAnchor.constraint(equalToConstant: 44),
            stateView.topAnchor.constraint(equalTo: safe.topAnchor),
            stateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            stateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            stateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    // MARK: Snapshots

    /// An update waits while the user is moving things, and while nobody can see this screen.
    /// Their own change of order does not wait for the grid to stop.
    private func applyIfIdle() {
        guard let update = pending, viewer == nil else { return }
        guard case .snapshot(let next) = update else {
            // The album is gone, and with it the reason for this screen.
            navigationController?.popToRootViewController(animated: isOnScreen)
            return
        }
        guard isOnScreen, !zoom.isActive, !sweeper.isActive, !scrubber.isDragging else { return }
        let isAsked = shown.map { $0.timeline.arrangement != next.timeline.arrangement } ?? true
        guard isAsked || !isMoving else { return }
        pending = nil
        apply(next, goesToTop: isAsked)
    }

    private var isMoving: Bool { grid.isDragging || grid.isDecelerating }

    private func apply(_ next: Snapshot, goesToTop: Bool) {
        let spots = goesToTop ? [] : topSpots()
        var next = next
        next.timeline = next.timeline.hiding(hiddenGroups.names)
        var looksNew = shown?.revision != next.revision
        if looksNew, hasNewHearts, let now = shown?.timeline, now.arrangement == next.timeline.arrangement {
            looksNew = !next.timeline.looksSame(as: now)
        }
        hasNewHearts = false
        shown = next
        selection = selection?.moved(to: next.timeline)
        if let album = next.album { titleView.title.text = album.title }
        if looksNew { reload(keeping: spots) }
        updatePicking()
        updateStatus()
    }

    /// Hearts change in place and at once, also while the viewer is open. An item that has to leave the grid because of
    /// it goes with the next snapshot.
    @objc private func heartsChanged(_ note: Notification) {
        guard var next = shown, let change = note.userInfo?["change"] as? Library.FavoritesChange else { return }
        next.timeline = next.timeline.setting(isFavorite: change.isFavorite, for: change.ids)
        shown = next
        hasNewHearts = true
        selection = selection?.moved(to: next.timeline)
        forEachVisibleCell { cell, path in
            if let id = cell.item?.id, change.ids.contains(id) { configure(cell, path) }
        }
    }

    private func reload(keeping spots: [Spot], leastHeight: CGFloat = 0) {
        guard let timeline = shown?.timeline else { return }
        if isMoving { grid.setContentOffset(grid.contentOffset, animated: false) }
        thumbnails.stopAllCaching()
        layout.leastHeight = leastHeight
        layout.counts = timeline.sections.map(\.shownCount)
        layout.headerHeight = timeline.arrangement.grouping == .none ? 0 : SectionHeaderView.height
        grid.reloadData()
        layout.refresh()
        restore(spots)
    }

    /// The first things on screen, or none at the very top. More than one, in case the first is deleted.
    /// A hidden group has only its header to go by.
    private func topSpots() -> [Spot] {
        guard let timeline = shown?.timeline, grid.contentOffset.y > topOffset + 1 else { return [] }
        let top = grid.contentOffset.y + grid.adjustedContentInset.top
        var spots: [Spot] = []
        for (section, rows) in layout.geometry.visible(minY: top, maxY: top + grid.bounds.height) {
            if timeline.sections[section].isHidden { spots.append(headerSpot(section, in: timeline)) }
            for row in rows {
                let y = layout.geometry.itemFrame(section: section, row: row).minY
                let id = timeline.item(section: section, row: row).id
                spots.append(Spot(anchor: .item(id), distance: y - grid.contentOffset.y))
                if spots.count == 12 { return spots }
            }
        }
        return spots
    }

    private func headerSpot(_ section: Int, in timeline: Timeline) -> Spot {
        Spot(anchor: .header(timeline.sections[section].key),
             distance: layout.geometry.headerFrame(section: section).minY - grid.contentOffset.y)
    }

    /// Needs an up to date `layout.geometry`. With no spots it goes to the top.
    private func restore(_ spots: [Spot]) {
        guard let timeline = shown?.timeline, !spots.isEmpty else { return relayout(at: topOffset) }
        for spot in spots {
            switch spot.anchor {
            case .item(let id):
                guard let flat = timeline.flatIndex(ofID: id) else { continue }
                return relayout(at: frame(flat).minY - spot.distance)
            case .header(let key):
                guard let section = timeline.sections.firstIndex(where: { $0.key == key }) else { continue }
                return relayout(at: layout.geometry.headerFrame(section: section).minY - spot.distance)
            }
        }
        relayout(at: grid.contentOffset.y)
    }

    /// Moves before laying out, so cells at the old place are never made.
    private func relayout(at y: CGFloat) {
        let target = CGPoint(x: grid.contentOffset.x, y: min(max(y, topOffset), bottomOffset))
        layout.invalidateLayout()
        grid.contentOffset = target
        grid.layoutIfNeeded()
        if grid.contentOffset != target { grid.contentOffset = target }
        updateScrubber()
    }

    /// Where an item is, or the header of its group while that is hidden.
    private func frame(_ flat: Int) -> CGRect {
        guard let timeline = shown?.timeline else { return .zero }
        let at = timeline.location(flat: flat)
        return timeline.sections[at.section].isHidden ? layout.geometry.headerFrame(section: at.section)
            : layout.geometry.itemFrame(section: at.section, row: at.row)
    }

    /// Nil for a path from before a reload. UIKit can still cancel prefetches for those.
    private func item(at path: IndexPath) -> MediaItem? {
        guard let timeline = shown?.timeline, timeline.sections.indices.contains(path.section),
              path.item < timeline.sections[path.section].shownCount else { return nil }
        return timeline.item(section: path.section, row: path.item)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        zoom.end()
        let spots = topSpots()
        let settle: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.view.layoutIfNeeded()
            self.layout.refresh()
            self.restore(spots)
        }
        coordinator.animate(alongsideTransition: { _ in settle() }, completion: { [weak self] _ in
            settle()
            self?.loadVisible()
        })
    }

    @objc private func textSizeChanged() {
        guard layout.headerHeight > 0 else { return }
        let spots = topSpots()
        layout.headerHeight = SectionHeaderView.height
        layout.refresh()
        restore(spots)
    }

    // MARK: Hiding groups

    private func toggleGroup(_ section: Int) {
        guard let timeline = shown?.timeline, timeline.sections.indices.contains(section) else { return }
        hiddenGroups.toggle(timeline.sections[section].key.name)
        redrawGroups(keeping: [headerSpot(section, in: timeline)], leastHeight: visibleBottom)
        let header = grid.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader,
                                            at: IndexPath(item: 0, section: section))
        (header as? SectionHeaderView)?.animateToggle()
    }

    private func setAllGroups(isHidden: Bool) {
        guard let timeline = shown?.timeline else { return }
        hiddenGroups.set(timeline.sections.map(\.key.name), isHidden: isHidden)
        redrawGroups(keeping: topSpots())
    }

    /// The items and their order stay, so what is picked does too.
    private func redrawGroups(keeping spots: [Spot], leastHeight: CGFloat = 0) {
        guard var next = shown else { return }
        next.timeline = next.timeline.hiding(hiddenGroups.names)
        shown = next
        UIView.transition(with: grid, duration: 0.2,
                          options: [.transitionCrossDissolve, .allowUserInteraction, .allowAnimatedContent], animations: {
            UIView.performWithoutAnimation { self.reload(keeping: spots, leastHeight: leastHeight) }
        }, completion: nil)
        updatePicking()
    }

    // MARK: Status

    @objc private func updateStatus() {
        updateSubtitle()
        bar.showProgress(library.scanProgress)
        let hasItems = (shown?.timeline.count ?? 0) > 0
        let canRead = library.access == .authorized || library.access == .limited
        bar.isHidden = !canRead
        grid.isHidden = !hasItems
        scrubber.isHidden = !hasItems
        stateView.isHidden = hasItems
        if !hasItems { showEmptyState() }
        updateButtons()
    }

    private func updateSubtitle() {
        guard let timeline = shown?.timeline else { return titleView.show(nil, otherwise: nil) }
        let count = Labels.count(timeline.count)
        let total = library.sizesUnavailable ? "File sizes unavailable" : Labels.bytes(timeline.totalBytes)
        titleView.show(library.scanProgress,
                       otherwise: library.sizesUnavailable || timeline.totalBytes > 0 ? "\(count) · \(total)" : count)
    }

    private func showEmptyState() {
        if let message = StateView.Message.missing(library.access) { return stateView.show(message) }
        guard let shown = shown else { return stateView.showLoading() }
        let isAlbum = feed.scope != .library
        if shown.itemCount > 0 {
            let wanted = shown.timeline.arrangement
            let kind = wanted.filter == .all ? "favorites" : (wanted.favoritesOnly ? "favorite " : "") + wanted.filter.rawValue
            stateView.show(.init(symbol: "line.3.horizontal.decrease.circle", title: "No \(kind)",
                                 detail: "\(isAlbum ? "This album" : "Your library") has other items.",
                                 action: ("Show All", { [weak self] in
                                     guard let self = self else { return }
                                     self.bar.arrangement.filter = .all
                                     self.bar.arrangement.favoritesOnly = false
                                     self.feed.arrangement = self.bar.arrangement
                                 })))
        } else if isAlbum {
            stateView.show(.init(symbol: "photo.on.rectangle", title: "No photos or videos",
                                 detail: "Items you add to this album in Photos show up here."))
        } else if library.access == .limited {
            stateView.show(.init(symbol: "photo.badge.plus", title: "Nothing chosen yet",
                                 detail: "Heft can only see the photos and videos you choose.",
                                 action: ("Choose Photos", { [weak self] in self?.manageAccess() })))
        } else {
            stateView.show(.init(symbol: "photo.on.rectangle", title: "No photos or videos",
                                 detail: "Items you add to Photos show up here."))
        }
    }

    private func updateButtons() {
        var wanted: [UIBarButtonItem] = []
        if selection != nil {
            wanted = [cancelButton]
        } else {
            if (shown?.timeline.count ?? 0) > 0 { wanted.append(selectButton) }
            if library.access == .limited, feed.scope == .library { wanted.append(manageButton) }
        }
        // Status changes several times a second during a scan. Replacing a button can drop a tap on it.
        if navigationItem.rightBarButtonItems ?? [] != wanted { navigationItem.rightBarButtonItems = wanted }
    }

    @objc private func manageAccess() { PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: self) }

    // MARK: Cells

    private func configure(_ cell: MediaCell, _ path: IndexPath) {
        guard let shown = shown, let item = item(at: path) else { return }
        cell.configure(item, showsSize: shown.timeline.arrangement.dependsOnSize)
    }

    private func pixelSide(in view: UICollectionView) -> Int {
        let side = (view.collectionViewLayout as? GridLayout)?.geometry.side ?? 0
        return Int((side * max(1, traitCollection.displayScale)).rounded())
    }

    private func load(_ cell: MediaCell, in view: UICollectionView? = nil, fast: Bool = false) {
        guard let shown = shown, let item = cell.item else { return }
        cell.token?.cancel()
        cell.token = thumbnails.load(item, in: shown.assets, pixelSide: pixelSide(in: view ?? grid), fast: fast) { [weak cell] in cell?.show($0) }
    }

    private func forEachVisibleCell(_ body: (MediaCell, IndexPath) -> Void) {
        for path in grid.indexPathsForVisibleItems {
            if let cell = grid.cellForItem(at: path) as? MediaCell { body(cell, path) }
        }
    }

    /// Reloads what is on screen at full thumbnail quality. Each cell keeps its image until a better one lands.
    private func loadVisible() {
        forEachVisibleCell { cell, _ in load(cell) }
    }

    // MARK: Scrubbing

    private func updateScrubber() {
        guard !scrubber.isDragging else { return }
        let travel = bottomOffset - topOffset
        scrubber.fraction = travel > 0 ? min(max((grid.contentOffset.y - topOffset) / travel, 0), 1) : 0
    }

    private func scrub(to fraction: CGFloat) {
        guard let timeline = shown?.timeline else { return }
        if grid.isDecelerating { grid.setContentOffset(grid.contentOffset, animated: false) }
        let y = topOffset + fraction * (bottomOffset - topOffset)
        grid.contentOffset = CGPoint(x: grid.contentOffset.x, y: y)
        // The row under the top edge, or the first one of the group whose header is there.
        let line = y - topOffset + 1
        if let at = layout.geometry.firstItem(atY: line) ?? layout.geometry.section(atY: line).map({ ($0, 0) }) {
            let item = timeline.item(section: at.section, row: at.row)
            scrubber.setLabel(Labels.position(item, sort: timeline.arrangement.sort))
        }
    }

    /// A fast drag replaces every cell on every frame. Asking for images at a slower beat than that
    /// keeps the frame free for moving, and only cells that lasted a beat are worth loading.
    private func scheduleFastLoad() {
        guard !isFastLoadDue else { return }
        isFastLoadDue = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self = self else { return }
            self.isFastLoadDue = false
            guard self.scrubber.isDragging else { return }
            self.forEachVisibleCell { cell, _ in if cell.token == nil { self.load(cell, fast: true) } }
        }
    }

    // MARK: Zooming

    private func setColumns(_ columns: Int, offset: CGFloat) {
        thumbnails.stopAllCaching()
        layout.columns = columns
        layout.refresh()
        relayout(at: offset)
        // Cells that were on screen before keep their pictures, which are now too coarse or needlessly fine.
        loadVisible()
        UserDefaults.standard.set(columns, forKey: Self.columnsKey)
    }

    // MARK: Picking

    @objc private func beginPicking() {
        guard selection == nil, let shown = shown else { return }
        selection = Selection(shown.timeline)
        grid.isEditing = true
        toolbarItems = [shareButton, .flexibleSpace(), UIBarButtonItem(customView: pickedLabel), .flexibleSpace()]
            + (library.source == .device ? [moreButton, deleteButton] : canRemove ? [deleteButton] : [])
        showSelectionToolbar(true)
        updateButtons()
        updatePicking()
    }

    @objc private func endPicking() {
        guard selection != nil else { return }
        selection = nil
        for path in grid.indexPathsForSelectedItems ?? [] { grid.deselectItem(at: path, animated: false) }
        grid.isEditing = false
        showSelectionToolbar(false)
        updateButtons()
        updatePicking()
    }

    private func pick(_ path: IndexPath) {
        guard let timeline = shown?.timeline, item(at: path) != nil else { return }
        selection?.insert(timeline.flatIndex(section: path.section, row: path.item), section: path.section)
        updateTotals()
    }

    private func toggle(section: Int) {
        beginPicking()
        guard shown?.timeline.sections.indices.contains(section) == true else { return }
        selection?.toggle(section: section)
        updatePicking()
    }

    /// Redraws ticks and totals from `selection`, the only record of what is picked.
    private func updatePicking() {
        forEachVisibleCell { syncTick($0, $1) }
        updateTotals()
    }

    private func updateTotals() {
        for path in grid.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader)
        where layout.counts.indices.contains(path.section) {
            let header = grid.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: path)
            (header as? SectionHeaderView)?.setPicked(selection?.holdsAll(ofSection: path.section) ?? false)
        }
        guard let selection = selection else { return }
        pickedLabel.text = selection.count == 0 ? "Select items"
            : "\(selection.count.formatted()) selected · \(Labels.bytes(selection.bytes))"
        pickedLabel.sizeToFit()
        shareButton.isEnabled = selection.count > 0
        deleteButton.isEnabled = selection.count > 0
        moreButton.isEnabled = selection.count > 0
    }

    /// UIKit keeps its own list of selected paths and uses it to tell a tap from an untap. Only cells
    /// on screen can be tapped, so bringing those in line is enough, even with 50,000 items picked.
    private func syncTick(_ cell: MediaCell, _ path: IndexPath) {
        guard let item = item(at: path) else { return }
        cell.isPicking = selection != nil
        let isPicked = selection?.contains(item) ?? false
        if isPicked {
            grid.selectItem(at: path, animated: false, scrollPosition: [])
        } else if selection != nil {
            grid.deselectItem(at: path, animated: false)
        }
        cell.isSelected = isPicked
    }

    @objc private func sharePicked() {
        guard let shown = shown, let items = selection?.items, !items.isEmpty else { return }
        ShareExporter.share(items, in: shown, from: navigationController ?? self, source: shareButton)
    }

    @objc private func deletePicked() {
        guard let shown = shown, let items = selection?.items, !items.isEmpty else { return }
        guard library.source == .shared else {
            return library.delete(items, in: shown) { [weak self] in self?.finishPicking($0, orSay: "Could not delete") }
        }
        confirmShared(SharedWarning.question(items: items.count), "Delete \(Labels.count(items.count).capitalized)", from: deleteButton) { [weak self] in
            guard let album = shown.album else { return }
            self?.library.remove(items, in: shown, from: album) { [weak self] in self?.finishPicking($0, orSay: "Could not delete") }
        }
    }

    private func finishPicking(_ outcome: Library.Outcome, orSay failure: String) {
        switch outcome {
        case .done: endPicking()
        case .cancelled: break
        case .failed(let message): showFailure(failure, message)
        }
    }

    /// Whether the user may take items out of the album on screen.
    private var canRemove: Bool { library.allowsChanges && shown?.album?.edits.contains(.remove) == true }

    private func pickedActions() -> [UIMenuElement] {
        guard let shown = shown, let items = selection?.items, !items.isEmpty else { return [] }
        var actions: [UIAction] = []
        let heart = { (title: String, symbol: String, isFavorite: Bool) in
            UIAction(title: title, image: UIImage(systemName: symbol)) { [weak self] _ in
                self?.library.setFavorite(isFavorite, items.filter { $0.isFavorite != isFavorite }, in: shown) { [weak self] outcome in
                    if case .failed(let message) = outcome { self?.showFailure("Could not change favorites", message) }
                }
            }
        }
        if items.contains(where: { !$0.isFavorite }) { actions.append(heart("Favorite", "heart", true)) }
        if items.contains(where: \.isFavorite) { actions.append(heart("Unfavorite", "heart.slash", false)) }
        actions.append(UIAction(title: "Add to Album", image: UIImage(systemName: "rectangle.stack.badge.plus")) { [weak self] _ in
            guard let self = self else { return }
            AlbumPicker.show(for: items, in: shown, of: self.library, thumbnails: self.thumbnails, from: self) { [weak self] in self?.endPicking() }
        })
        if canRemove, let album = shown.album {
            actions.append(UIAction(title: "Remove from Album", image: UIImage(systemName: "rectangle.stack.badge.minus")) { [weak self] _ in
                self?.library.remove(items, in: shown, from: album) { [weak self] in self?.finishPicking($0, orSay: "Could not remove") }
            })
        }
        return actions
    }

    // MARK: Viewer

    private func open(_ flat: Int) {
        guard let shown = shown, viewer == nil else { return }
        zoom.end()
        let viewer = ViewerController(library: library, thumbnails: thumbnails, thumbnailSide: pixelSide,
                                      snapshot: shown, flat: flat)
        viewer.host = self
        self.viewer = viewer
        if #available(iOS 18.0, *) {
            let options = UIViewController.Transition.ZoomOptions()
            options.interactiveDismissShouldBegin = { [weak viewer] context in
                context.willBegin && viewer?.canDragAway == true
            }
            options.alignmentRectProvider = { [weak viewer] _ in viewer?.mediaRect }
            viewer.modalPresentationStyle = .fullScreen
            // Asked again on the way out, when the viewer may be on another item.
            viewer.preferredTransition = .zoom(options: options, sourceViewProvider: { [weak self, weak viewer] _ in
                guard let flat = viewer?.gridFlat else { return nil }
                return self?.revealInGrid(flat)
            })
        } else {
            viewer.modalPresentationStyle = .overFullScreen
            viewer.modalTransitionStyle = .crossDissolve
        }
        present(viewer, animated: true, completion: nil)
    }
}

// MARK: - Viewer host

extension GridViewController: ViewerHost {
    @discardableResult
    func revealInGrid(_ flat: Int) -> UIView? {
        guard let timeline = shown?.timeline, flat < timeline.count else { return nil }
        let target = frame(flat)
        let visible = grid.bounds.inset(by: grid.adjustedContentInset)
        if !visible.contains(target) { relayout(at: target.midY - grid.bounds.height / 2) }
        let at = timeline.location(flat: flat)
        return (grid.cellForItem(at: IndexPath(item: at.row, section: at.section)) as? MediaCell)?.thumbnailView
    }

    func viewerDidClose() {
        viewer = nil
        applyIfIdle()
    }
}

// MARK: - Collection view

extension GridViewController: UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
    func numberOfSections(in collectionView: UICollectionView) -> Int { layout.counts.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        layout.counts[section]
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: MediaCell.reuseID, for: indexPath)
        if let cell = cell as? MediaCell { configure(cell, indexPath) }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        let view = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: SectionHeaderView.reuseID,
                                                                   for: indexPath)
        if let header = view as? SectionHeaderView, let shown = shown {
            let section = indexPath.section
            header.configure(shown.timeline.sections[section], isPicked: selection?.holdsAll(ofSection: section) ?? false)
            header.onTick = { [weak self] in self?.toggle(section: section) }
            header.onToggle = { [weak self] in self?.toggleGroup(section) }
        }
        return view
    }

    /// Loads start here and not in `cellForItemAt`, which UIKit also calls for cells it only prepares.
    /// So a cell has a load exactly while it is on screen.
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        guard let cell = cell as? MediaCell, let item = cell.item else { return }
        guard collectionView === grid else {
            cell.isPicking = selection != nil
            cell.isSelected = selection?.contains(item) ?? false
            return load(cell, in: collectionView)
        }
        syncTick(cell, indexPath)
        if scrubber.isDragging {
            if let image = thumbnails.cached(item, pixelSide: pixelSide) { cell.show(.image(image)) }
            scheduleFastLoad()
        } else {
            load(cell)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        (cell as? MediaCell)?.stopLoading()
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        guard let shown = shown, !scrubber.isDragging else { return }
        thumbnails.startCaching(indexPaths.compactMap(item(at:)), in: shown.assets, pixelSide: pixelSide)
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        guard let shown = shown else { return }
        thumbnails.stopCaching(indexPaths.compactMap(item(at:)), in: shown.assets, pixelSide: pixelSide)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if selection != nil { return pick(indexPath) }
        collectionView.deselectItem(at: indexPath, animated: false)
        guard let timeline = shown?.timeline, item(at: indexPath) != nil else { return }
        open(timeline.flatIndex(section: indexPath.section, row: indexPath.item))
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        guard let timeline = shown?.timeline, item(at: indexPath) != nil else { return }
        selection?.remove(timeline.flatIndex(section: indexPath.section, row: indexPath.item), section: indexPath.section)
        updateTotals()
    }

    /// The grid is already where the zoom is going, so a scroll can take over at once.
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { zoom.end() }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === grid else { return }
        // The space below a group that was hidden goes as soon as it is out of sight.
        if layout.leastHeight > max(layout.geometry.contentHeight, visibleBottom) {
            layout.leastHeight = visibleBottom
            layout.invalidateLayout()
        }
        updateScrubber()
        let isLong = layout.geometry.contentHeight > grid.bounds.height * 2
        if isLong, scrollView.isDragging || scrollView.isDecelerating { scrubber.poke() }
    }

    // The scroll view still reports that it is moving inside these two, so look again one turn later.
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { DispatchQueue.main.async { [weak self] in self?.applyIfIdle() } }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        DispatchQueue.main.async { [weak self] in self?.applyIfIdle() }
    }
}

// MARK: - Sweeping

extension GridViewController: SweepPicking {
    var isPicking: Bool { selection != nil }

    func pickable(at point: CGPoint) -> Int? {
        guard let path = grid.indexPathForItem(at: point), item(at: path) != nil else { return nil }
        return shown?.timeline.flatIndex(section: path.section, row: path.item)
    }

    func item(near point: CGPoint) -> Int? {
        guard let at = layout.geometry.item(near: point) else { return nil }
        return shown?.timeline.flatIndex(section: at.section, row: at.row)
    }

    func beginSweep(at index: Int) -> Bool {
        beginPicking()
        beforeSweep = selection
        guard let selection = selection, let timeline = shown?.timeline else { return true }
        return !selection.contains(timeline[index])
    }

    func sweep(_ change: Sweep.Change, adds: Bool) {
        guard let before = beforeSweep else { return }
        selection?.follow(change, adds: adds, before: before)
        updatePicking()
    }

    func endSweep() {
        beforeSweep = nil
        applyIfIdle()
    }
}

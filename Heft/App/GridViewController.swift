import Photos
import PhotosUI
import UIKit

/// The library as a grid.
final class GridViewController: UIViewController {
    /// Where an item sat on screen, so a new layout can put it back there.
    private struct Spot {
        let id: String
        let distance: CGFloat
    }

    private let library: Library
    private let thumbnails = Thumbnails()
    private let layout = GridLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let bar = FilterBar()
    private let titleView = TitleView()
    private let scrubber = ScrubberView()
    private let stateView = StateView()
    private let pickedLabel = UILabel()
    private lazy var shareButton = UIBarButtonItem(barButtonSystemItem: .action, target: self, action: #selector(sharePicked))
    private lazy var deleteButton = UIBarButtonItem(barButtonSystemItem: .trash, target: self, action: #selector(deletePicked))
    private lazy var selectButton = UIBarButtonItem(title: "Select", style: .plain, target: self, action: #selector(beginPicking))
    private lazy var manageButton = UIBarButtonItem(title: "Manage", style: .plain, target: self, action: #selector(manageAccess))
    private lazy var cancelButton = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(endPicking))
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    private var shown: Snapshot?
    /// The newest snapshot that arrived while the grid was busy.
    private var pending: Snapshot?
    /// Nil unless the user is picking items.
    private var selection: Selection?
    private weak var viewer: ViewerController?
    /// Columns when the running pinch began.
    private var pinchStart: Int?
    private var isSweeping = false
    private var isFastLoadDue = false

    private static let columnsKey = "columns"
    private var isPad: Bool { traitCollection.userInterfaceIdiom == .pad }
    private var pixelSide: Int { Int((layout.geometry.side * max(1, traitCollection.displayScale)).rounded()) }
    private var topOffset: CGFloat { -grid.adjustedContentInset.top }
    private var bottomOffset: CGFloat {
        max(topOffset, layout.geometry.contentHeight + grid.adjustedContentInset.bottom - grid.bounds.height)
    }

    init(library: Library) {
        self.library = library
        super.init(nibName: nil, bundle: nil)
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
        library.onSnapshot = { [weak self] snapshot in
            self?.pending = snapshot
            self?.applyIfIdle()
        }
        library.onStatus = { [weak self] in self?.updateStatus() }
        updateStatus()
        library.start()
    }

    private func setUpBars() {
        let look = UINavigationBarAppearance()
        look.configureWithOpaqueBackground()
        look.backgroundColor = .systemBackground
        look.shadowColor = .clear
        navigationItem.standardAppearance = look
        navigationItem.scrollEdgeAppearance = look
        navigationItem.compactAppearance = look
        navigationItem.titleView = titleView
        bar.arrangement = library.arrangement
        bar.onChange = { [weak self] in self?.library.arrangement = $0 }

        pickedLabel.font = .preferredFont(forTextStyle: .subheadline)
        pickedLabel.adjustsFontForContentSizeCategory = true
        pickedLabel.maximumContentSizeCategory = .extraExtraLarge
        deleteButton.tintColor = .systemRed
        toolbarItems = [shareButton, .flexibleSpace(), UIBarButtonItem(customView: pickedLabel), .flexibleSpace(), deleteButton]
        NotificationCenter.default.addObserver(self, selector: #selector(textSizeChanged),
                                               name: UIContentSizeCategory.didChangeNotification, object: nil)
    }

    private func setUpGrid() {
        grid.backgroundColor = .systemBackground
        grid.dataSource = self
        grid.delegate = self
        grid.prefetchDataSource = self
        grid.alwaysBounceVertical = true
        grid.showsVerticalScrollIndicator = false
        grid.allowsMultipleSelectionDuringEditing = true
        grid.register(MediaCell.self, forCellWithReuseIdentifier: MediaCell.reuseID)
        grid.register(SectionHeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                      withReuseIdentifier: SectionHeaderView.reuseID)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.delegate = self
        grid.addGestureRecognizer(pinch)
        grid.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:))))
        scrubber.onDrag = { [weak self] in self?.scrub(to: $0) }
        scrubber.onDragEnd = { [weak self] in
            self?.loadVisible()
            self?.applyIfIdle()
        }
    }

    private func setUpConstraints() {
        for item in [grid, bar, scrubber, stateView] as [UIView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: safe.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            grid.topAnchor.constraint(equalTo: bar.bottomAnchor),
            grid.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrubber.topAnchor.constraint(equalTo: grid.topAnchor, constant: 8),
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

    /// A new snapshot waits while the user is moving things. Their own change of order does not.
    private func applyIfIdle() {
        guard let next = pending, viewer == nil, pinchStart == nil, !isSweeping, !scrubber.isDragging else { return }
        let isAsked = shown.map { $0.timeline.arrangement != next.timeline.arrangement } ?? true
        let isMoving = grid.isDragging || grid.isDecelerating
        guard isAsked || !isMoving else { return }
        if isMoving { grid.setContentOffset(grid.contentOffset, animated: false) }
        pending = nil
        apply(next, goesToTop: isAsked)
    }

    private func apply(_ next: Snapshot, goesToTop: Bool) {
        let spots = goesToTop ? [] : topSpots()
        let looksNew = shown?.revision != next.revision
        shown = next
        selection = selection?.moved(to: next.timeline)
        if looksNew {
            thumbnails.stopAllCaching()
            layout.counts = next.timeline.sections.map(\.range.count)
            layout.headerHeight = next.timeline.arrangement.grouping == .none ? 0 : SectionHeaderView.height
            grid.reloadData()
            layout.refresh()
            restore(spots)
        } else {
            // Same picture, new fetch result. Only marks such as favorites can differ.
            forEachVisibleCell { configure($0, $1) }
        }
        updatePicking()
        updateStatus()
    }

    /// The first items on screen, or none at the very top. More than one, in case the first is deleted.
    private func topSpots() -> [Spot] {
        guard let timeline = shown?.timeline, grid.contentOffset.y > topOffset + 1 else { return [] }
        let top = grid.contentOffset.y + grid.adjustedContentInset.top
        var spots: [Spot] = []
        for (section, rows) in layout.geometry.visible(minY: top, maxY: top + grid.bounds.height) {
            for row in rows {
                let y = layout.geometry.itemFrame(section: section, row: row).minY
                spots.append(Spot(id: timeline.item(section: section, row: row).id, distance: y - grid.contentOffset.y))
                if spots.count == 12 { return spots }
            }
        }
        return spots
    }

    /// Needs an up to date `layout.geometry`. With no spots it goes to the top.
    private func restore(_ spots: [Spot]) {
        guard let timeline = shown?.timeline, !spots.isEmpty else { return relayout(at: topOffset) }
        for spot in spots {
            guard let flat = timeline.flatIndex(ofID: spot.id) else { continue }
            return relayout(at: frame(flat).minY - spot.distance)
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

    private func frame(_ flat: Int) -> CGRect {
        guard let timeline = shown?.timeline else { return .zero }
        let at = timeline.location(flat: flat)
        return layout.geometry.itemFrame(section: at.section, row: at.row)
    }

    /// Nil for a path from before a reload. UIKit can still cancel prefetches for those.
    private func item(at path: IndexPath) -> MediaItem? {
        guard let timeline = shown?.timeline, timeline.sections.indices.contains(path.section),
              path.item < timeline.sections[path.section].range.count else { return nil }
        return timeline.item(section: path.section, row: path.item)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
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

    // MARK: Status

    private func updateStatus() {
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
        guard let timeline = shown?.timeline else { return titleView.subtitle.text = nil }
        if let scan = library.scanProgress {
            titleView.subtitle.text = "Reading sizes, \(scan.done.formatted()) of \(scan.total.formatted())"
        } else {
            let count = Labels.count(timeline.count)
            let total = library.sizesUnavailable ? "File sizes unavailable" : Labels.bytes(timeline.totalBytes)
            titleView.subtitle.text = library.sizesUnavailable || timeline.totalBytes > 0 ? "\(count) · \(total)" : count
        }
    }

    private func showEmptyState() {
        switch library.access {
        case .notDetermined:
            stateView.show(.init(symbol: "photo.on.rectangle.angled", title: "Your photos, by size",
                                 detail: "Allow access to see what takes up the most space. Nothing leaves your device."))
        case .denied, .restricted:
            stateView.show(.init(symbol: "lock", title: "No access to Photos",
                                 detail: "Heft can only sort your library if you allow access in Settings.",
                                 action: ("Open Settings", {
                                     guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                                     UIApplication.shared.open(url, options: [:], completionHandler: nil)
                                 })))
        default:
            guard let shown = shown else { return stateView.showLoading() }
            if shown.fetch.count > 0 {
                let kind = shown.timeline.arrangement.filter == .videos ? "videos" : "photos"
                stateView.show(.init(symbol: "line.3.horizontal.decrease.circle", title: "No \(kind)",
                                     detail: "Your library has other items.", action: ("Show All", { [weak self] in
                                         guard let self = self else { return }
                                         self.bar.arrangement.filter = .all
                                         self.library.arrangement = self.bar.arrangement
                                     })))
            } else if library.access == .limited {
                stateView.show(.init(symbol: "photo.badge.plus", title: "Nothing chosen yet",
                                     detail: "Heft can only see the photos and videos you choose.",
                                     action: ("Choose Photos", { [weak self] in self?.manageAccess() })))
            } else {
                stateView.show(.init(symbol: "photo.on.rectangle", title: "No photos or videos",
                                     detail: "Items you add to Photos show up here."))
            }
        }
    }

    private func updateButtons() {
        var wanted: [UIBarButtonItem] = []
        if selection != nil {
            wanted = [cancelButton]
        } else {
            if (shown?.timeline.count ?? 0) > 0 { wanted.append(selectButton) }
            if library.access == .limited { wanted.append(manageButton) }
        }
        // Status changes several times a second during a scan. Replacing a button can drop a tap on it.
        if navigationItem.rightBarButtonItems ?? [] != wanted { navigationItem.rightBarButtonItems = wanted }
    }

    @objc private func manageAccess() { PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: self) }

    // MARK: Cells

    private func configure(_ cell: MediaCell, _ path: IndexPath) {
        guard let shown = shown, let item = item(at: path) else { return }
        cell.configure(item, marks: shown.marks(for: item), showsSize: shown.timeline.arrangement.dependsOnSize)
    }

    private func load(_ cell: MediaCell, fast: Bool = false) {
        guard let shown = shown, let item = cell.item else { return }
        cell.token?.cancel()
        cell.token = thumbnails.load(item, in: shown, pixelSide: pixelSide, fast: fast) { [weak cell] in cell?.show($0) }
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
        // The row under the top edge, or the first one below a header.
        let at = layout.geometry.firstItem(atY: y - topOffset + 1)
        if let at = at {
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

    // MARK: Pinching

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began:
            pinchStart = layout.columns
            grid.isScrollEnabled = false
            haptic.prepare()
        case .changed:
            guard let start = pinchStart, pinch.scale > 0 else { return }
            let columns = min(max(Int((CGFloat(start) / pinch.scale).rounded()), 2), isPad ? 14 : 8)
            if columns != layout.columns { setColumns(columns, around: pinch.location(in: grid)) }
        case .ended, .cancelled, .failed:
            pinchStart = nil
            grid.isScrollEnabled = true
            UserDefaults.standard.set(layout.columns, forKey: Self.columnsKey)
            loadVisible()
            applyIfIdle()
        default:
            break
        }
    }

    /// Keeps the same part of the same item under `point`, which is in the grid's coordinates.
    private func setColumns(_ columns: Int, around point: CGPoint) {
        let path = grid.indexPathForItem(at: point)
        guard let at = path.map({ (section: $0.section, row: $0.item) }) ?? layout.geometry.firstItem(atY: point.y)
        else { return }
        let old = layout.geometry.itemFrame(section: at.section, row: at.row)
        let depth = old.height > 0 ? min(max((point.y - old.minY) / old.height, 0), 1) : 0
        let finger = point.y - grid.contentOffset.y
        thumbnails.stopAllCaching()
        layout.columns = columns
        layout.refresh()
        let new = layout.geometry.itemFrame(section: at.section, row: at.row)
        UIView.transition(with: grid, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction], animations: {
            UIView.performWithoutAnimation { self.relayout(at: new.minY + depth * new.height - finger) }
        }, completion: nil)
        haptic.impactOccurred()
        haptic.prepare()
    }

    // MARK: Picking

    @objc private func pressed(_ press: UILongPressGestureRecognizer) {
        guard press.state == .began, let path = grid.indexPathForItem(at: press.location(in: grid)) else { return }
        if selection == nil { beginPicking() }
        haptic.impactOccurred()
        pick(path)
        if let cell = grid.cellForItem(at: path) as? MediaCell { syncTick(cell, path) }
    }

    @objc private func beginPicking() {
        guard selection == nil, let shown = shown else { return }
        selection = Selection(shown.timeline)
        grid.isEditing = true
        navigationController?.setToolbarHidden(false, animated: true)
        updateButtons()
        updatePicking()
    }

    @objc private func endPicking() {
        selection = nil
        for path in grid.indexPathsForSelectedItems ?? [] { grid.deselectItem(at: path, animated: false) }
        grid.isEditing = false
        navigationController?.setToolbarHidden(true, animated: true)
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
    }

    /// UIKit keeps its own list of selected paths and uses it to tell a tap from an untap. Only cells
    /// on screen can be tapped, so bringing those in line is enough, even with 50,000 items picked.
    private func syncTick(_ cell: MediaCell, _ path: IndexPath) {
        guard let item = item(at: path) else { return }
        cell.isPicking = selection != nil
        // During a sweep UIKit marks a run of cells and reports them one by one. Its marks are ahead of ours.
        guard !isSweeping else { return }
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
        library.delete(items, in: shown) { [weak self] outcome in
            switch outcome {
            case .done: self?.endPicking()
            case .cancelled: break
            case .failed(let message): self?.showFailure("Could not delete", message)
            }
        }
    }

    // MARK: Viewer

    private func open(_ flat: Int) {
        guard let shown = shown, viewer == nil else { return }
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
        }
        return view
    }

    /// Loads start here and not in `cellForItemAt`, which UIKit also calls for cells it only prepares.
    /// So a cell has a load exactly while it is on screen.
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        guard let cell = cell as? MediaCell, let item = cell.item else { return }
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
        thumbnails.startCaching(indexPaths.compactMap(item(at:)), in: shown, pixelSide: pixelSide)
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        guard let shown = shown else { return }
        thumbnails.stopCaching(indexPaths.compactMap(item(at:)), in: shown, pixelSide: pixelSide)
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

    func collectionView(_ collectionView: UICollectionView,
                        shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath) -> Bool { selection != nil }

    func collectionView(_ collectionView: UICollectionView,
                        didBeginMultipleSelectionInteractionAt indexPath: IndexPath) { isSweeping = true }

    func collectionViewDidEndMultipleSelectionInteraction(_ collectionView: UICollectionView) {
        isSweeping = false
        updatePicking()
        applyIfIdle()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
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

extension GridViewController: UIGestureRecognizerDelegate {
    /// A pinch often starts as a scroll. Without this the scroll would win and the pinch never begin.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer === grid.panGestureRecognizer
    }
}

/// The app name and library totals, held to the left of the navigation bar.
private final class TitleView: UIView {
    let subtitle = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        let title = UILabel()
        title.text = "Heft"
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
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    /// Asks for all the room there is. The bar would otherwise center a view this small.
    override var intrinsicContentSize: CGSize { UIView.layoutFittingExpandedSize }
}

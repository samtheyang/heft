import Photos
import UIKit

private extension AlbumSort {
    var title: String {
        switch self {
        case .size: return "Size"
        case .count: return "Items"
        case .newest: return "Newest"
        case .name: return "Name"
        }
    }
}

/// Every album as a cover with its totals. The user's own can be picked and deleted together. Shared ones have a tab
/// of their own, where that takes a switch to Edit.
final class AlbumsViewController: UIViewController {
    private struct Section {
        let title: String
        let albums: [Album]
    }

    private static let margin: CGFloat = 16
    private static let spacing: CGFloat = 14
    private static let columnsKey = "albumColumns"
    /// Until the user zooms, covers get at least this wide, and there are never fewer than two in a row.
    private static let leastSide: CGFloat = 165

    private let library: Library
    private let thumbnails: Thumbnails
    private let layout = GridLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private lazy var zoom = GridZoom(grid: grid, layout: layout, limits: limits) { [weak self] in self?.setUp($0) }
    private lazy var sweeper = SweepPicker(grid, for: self)
    private let sortPill = UIButton(type: .system)
    /// Deletes every empty album. There only while there are some.
    private let emptyPill = UIButton(type: .system)
    /// Chooses between View Only and Edit. Only for shared albums.
    private let modePill = UIButton(type: .system)
    private lazy var bar = PillBar(isShared ? [sortPill, modePill] : [sortPill, emptyPill])
    private lazy var titleView = TitleView(isShared ? "Shared" : "Albums")
    private let stateView = StateView()
    private let pickedLabel = UILabel.selectionTotal()
    private lazy var deleteButton = UIBarButtonItem(barButtonSystemItem: .trash, target: self, action: #selector(deletePicked))
    private lazy var selectButton = UIBarButtonItem(title: "Select", style: .plain, target: self, action: #selector(beginPicking))
    private lazy var cancelButton = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(endPicking))

    private var shown: AlbumsSnapshot?
    private var sections: [Section] = []
    private var isOnScreen = false
    private var isDeletingEmpty = false
    /// Ids of the picked albums. Nil unless the user is picking.
    private var picked: Set<String>? {
        didSet { if picked != oldValue { removal = nil } }
    }
    /// The picks that the running sweep started from.
    private var beforeSweep: Set<String>?
    /// What deleting the picked albums would do, and the snapshot that says so. Nil until it is worked out.
    private var removal: (plan: AlbumRemoval, snapshot: AlbumsSnapshot)?

    private var isShared: Bool { library.source == .shared }
    private var limits: ClosedRange<Int> { traitCollection.userInterfaceIdiom == .pad ? 2...8 : 1...4 }

    init(library: Library, thumbnails: Thumbnails) {
        self.library = library
        self.thumbnails = thumbnails
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    // MARK: Setup

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        setUpBars()
        setUpGrid()
        setUpConstraints()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(updateStatus), name: Library.statusDidChange, object: library)
        center.addObserver(self, selector: #selector(applyIfIdle), name: Library.albumsDidChange, object: library)
        center.addObserver(self, selector: #selector(textSizeChanged),
                           name: UIContentSizeCategory.didChangeNotification, object: nil)
        updateStatus()
        // Shared albums are read only once somebody looks at them.
        library.start()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        isOnScreen = true
        applyIfIdle()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isOnScreen = false
        zoom.end()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fitLayout()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        zoom.end()
    }

    private func setUpBars() {
        titleView.install(in: navigationItem, isPad: traitCollection.userInterfaceIdiom == .pad)
        navigationItem.backButtonTitle = isShared ? "Shared" : "Albums"
        navigationItem.backButtonDisplayMode = .minimal
        updateSortMenu()
        updateModePill()
        emptyPill.addTarget(self, action: #selector(deleteEmpty), for: .touchUpInside)
        deleteButton.tintColor = .systemRed
        toolbarItems = [.flexibleSpace(), UIBarButtonItem(customView: pickedLabel), .flexibleSpace(), deleteButton]
    }

    private func updateSortMenu() {
        sortPill.menu = UIMenu(title: "Sort by", children: AlbumSort.allCases.map { sort in
            UIAction(title: sort.title, state: sort == library.albumSort ? .on : .off) { [weak self] _ in
                self?.library.albumSort = sort
                self?.updateSortMenu()
            }
        })
        sortPill.showPill(library.albumSort.title, "arrow.up.arrow.down", isOn: true)
        sortPill.accessibilityLabel = "Sort by \(library.albumSort.title)"
    }

    private func updateModePill() {
        let isOn = library.allowsChanges
        modePill.menu = UIMenu(title: "", children: [("View Only", false), ("Edit", true)].map { title, allows in
            UIAction(title: title, state: allows == isOn ? .on : .off) { [weak self] _ in
                self?.endPicking()
                self?.library.allowsChanges = allows
                self?.updateModePill()
            }
        })
        let title = isOn ? "Edit" : "View Only"
        modePill.showPill(title, isOn ? "pencil" : "eye", isOn: isOn)
        modePill.accessibilityLabel = "Mode: \(title)"
    }

    private func setUpGrid() {
        grid.backgroundColor = .systemBackground
        grid.alwaysBounceVertical = true
        setUp(grid)
        zoom.onChange = { [weak self] in self?.setColumns($0, offset: $1) }
        zoom.onEnd = { [weak self] in self?.applyIfIdle() }
        // The grid is not a direct child, so bars that react to scrolling have to be told about it.
        setContentScrollView(grid)
        _ = sweeper
    }

    /// The grid and the spares that a zoom draws are filled the same way.
    private func setUp(_ view: UICollectionView) {
        view.dataSource = self
        view.delegate = self
        view.register(AlbumCell.self, forCellWithReuseIdentifier: AlbumCell.reuseID)
        view.register(AlbumHeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                      withReuseIdentifier: AlbumHeaderView.reuseID)
    }

    private func setUpConstraints() {
        for item in [zoom.stage, bar, stateView] as [UIView] {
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
            stateView.topAnchor.constraint(equalTo: safe.topAnchor),
            stateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            stateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            stateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    /// Margins follow the safe area, and captions the text size.
    private func fitLayout() {
        let safe = view.safeAreaInsets, margin = Self.margin + max(safe.left, safe.right)
        let width = view.bounds.width - 2 * margin
        guard width > 0 else { return }
        let style = GridStyle(spacing: Self.spacing, lineSpacing: 18, margin: margin, caption: AlbumCell.textHeight, isSteady: true)
        let saved = UserDefaults.standard.integer(forKey: Self.columnsKey)
        let fitting = max(2, Int((width + Self.spacing) / (Self.leastSide + Self.spacing)))
        let columns = min(max(saved > 0 ? saved : fitting, limits.lowerBound), limits.upperBound)
        guard style != layout.style || columns != layout.columns || AlbumHeaderView.height != layout.headerHeight else { return }
        zoom.end()
        (layout.style, layout.columns, layout.headerHeight) = (style, columns, AlbumHeaderView.height)
        layout.invalidateLayout()
        for header in grid.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader) {
            (header as? AlbumHeaderView)?.margin = margin
        }
        grid.layoutIfNeeded()
        loadVisible()
    }

    @objc private func textSizeChanged() { fitLayout() }

    private func setColumns(_ columns: Int, offset: CGFloat) {
        UserDefaults.standard.set(columns, forKey: Self.columnsKey)
        layout.columns = columns
        layout.refresh()
        layout.invalidateLayout()
        let target = CGPoint(x: 0, y: offset)
        // Before laying out, so cells at the old place are never made.
        grid.contentOffset = target
        grid.layoutIfNeeded()
        if grid.contentOffset != target { grid.contentOffset = target }
        loadVisible()
    }

    // MARK: Snapshots

    /// New albums wait while the user is scrolling, and while nobody can see this screen. A new sort does not
    /// wait for the grid to stop.
    @objc private func applyIfIdle() {
        guard isOnScreen, !zoom.isActive, !sweeper.isActive, let next = library.albums else { return }
        let looksNew = shown?.revision != next.revision
        guard looksNew || shown?.assets !== next.assets else { return }
        let isAsked = shown?.sort != next.sort
        guard isAsked || !(grid.isDragging || grid.isDecelerating) else { return }
        shown = next
        sections = [
            Section(title: isShared ? "Shared albums" : "My Albums", albums: next.shelf.user),
            Section(title: "From iOS", albums: next.shelf.automatic),
        ].filter { !$0.albums.isEmpty }
        picked?.formIntersection(next.shelf.user.filter(\.canDelete).map(\.id))
        if looksNew {
            layout.counts = sections.map(\.albums.count)
            grid.reloadData()
            layout.refresh()
            if isAsked { grid.setContentOffset(CGPoint(x: 0, y: -grid.adjustedContentInset.top), animated: false) }
        } else {
            // The same albums from a new read of the library. A cover may have been edited.
            loadVisible()
        }
        updateTotals()
        updateStatus()
    }

    private func album(at path: IndexPath) -> Album? {
        guard sections.indices.contains(path.section) else { return nil }
        let albums = sections[path.section].albums
        return albums.indices.contains(path.item) ? albums[path.item] : nil
    }

    // MARK: Status

    @objc private func updateStatus() {
        let count = sections.reduce(0) { $0 + $1.albums.count }
        titleView.show(library.scanProgress, otherwise: shown == nil ? nil : Labels.albums(count))
        bar.showProgress(library.scanProgress)
        bar.isHidden = count == 0
        grid.isHidden = count == 0
        stateView.isHidden = count > 0
        if count == 0 { showEmptyState() }
        updateButtons()
    }

    private func showEmptyState() {
        if let message = StateView.Message.missing(library.access) { return stateView.show(message) }
        guard shown != nil else { return stateView.showLoading() }
        if library.access == .limited {
            stateView.show(.init(symbol: "rectangle.stack", title: "No albums to show",
                                 detail: "iOS shares your albums only with apps that can see your whole library.",
                                 action: StateView.Message.openSettings))
        } else if isShared {
            stateView.show(.init(symbol: "rectangle.stack.person.crop", title: "No shared albums",
                                 detail: "Albums you share or join in Photos show up here."))
        } else {
            stateView.show(.init(symbol: "rectangle.stack", title: "No albums",
                                 detail: "Albums you make in Photos show up here."))
        }
    }

    private func updateButtons() {
        updateEmptyPill()
        let canPick = library.allowsChanges && shown?.shelf.user.contains(where: \.canDelete) ?? false
        let wanted = picked != nil ? [cancelButton] : canPick ? [selectButton] : []
        // Status changes several times a second during a scan. Replacing a button can drop a tap on it.
        if navigationItem.rightBarButtonItems ?? [] != wanted { navigationItem.rightBarButtonItems = wanted }
    }

    private func updateEmptyPill() {
        let count = shown?.shelf.emptyAlbums.count ?? 0
        emptyPill.isHidden = count == 0 || picked != nil
        guard count > 0 else { return }
        emptyPill.showPill("Delete \(count.formatted()) Empty", "trash", isOn: true)
        emptyPill.configuration?.baseForegroundColor = .systemRed
        emptyPill.configuration?.baseBackgroundColor = .systemRed
        emptyPill.accessibilityLabel = "Delete \(count.formatted()) empty \(count == 1 ? "album" : "albums")"
        emptyPill.isEnabled = !isDeletingEmpty
    }

    // MARK: Covers

    private func load(_ cell: AlbumCell, _ album: Album, in view: UICollectionView? = nil) {
        cell.stopLoading()
        guard let shown = shown, let cover = album.cover else { return }
        let item = shown.items[Int(cover)]
        let side = ((view ?? grid).collectionViewLayout as? GridLayout)?.geometry.side ?? 0
        let pixelSide = Int((side * max(1, traitCollection.displayScale)).rounded())
        cell.token = thumbnails.load(item, in: shown.assets, pixelSide: pixelSide, fast: false) { [weak cell] in cell?.show($0) }
    }

    private func forEachVisibleCell(_ body: (AlbumCell, Album) -> Void) {
        for path in grid.indexPathsForVisibleItems {
            if let cell = grid.cellForItem(at: path) as? AlbumCell, let album = album(at: path) { body(cell, album) }
        }
    }

    private func loadVisible() { forEachVisibleCell { load($0, $1) } }

    // MARK: Picking

    @objc private func beginPicking() {
        guard picked == nil else { return }
        picked = []
        showSelectionToolbar(true)
        updatePicking()
    }

    @objc private func endPicking() {
        guard picked != nil else { return }
        picked = nil
        showSelectionToolbar(false)
        updatePicking()
    }

    private func updatePicking() {
        forEachVisibleCell { syncTick($0, $1) }
        updateTotals()
        updateButtons()
    }

    private func syncTick(_ cell: AlbumCell, _ album: Album) {
        cell.showPicking(canPick: album.canDelete, isPicked: picked.map { $0.contains(album.id) })
    }

    /// Working out what would be deleted goes through the items of every album, so that happens elsewhere.
    /// Delete waits for it, because it deletes exactly what the toolbar says.
    private func updateTotals() {
        guard let picked = picked, let shown = shown else { return }
        deleteButton.isEnabled = removal != nil
        guard !picked.isEmpty else { return showTotal("Select albums") }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let plan = AlbumRemoval(ids: picked, shelf: shown.shelf, items: shown.items)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.picked == picked, self.shown?.revision == shown.revision else { return }
                self.removal = (plan, shown)
                self.deleteButton.isEnabled = true
                self.showTotal(plan.summary)
            }
        }
    }

    private func showTotal(_ text: String) {
        pickedLabel.text = text
        pickedLabel.sizeToFit()
    }

    /// Goes straight to the question that iOS asks. Nothing but empty albums can go, so Heft adds none.
    @objc private func deleteEmpty() {
        guard let albums = shown?.shelf.emptyAlbums, !albums.isEmpty, !isDeletingEmpty else { return }
        isDeletingEmpty = true
        updateEmptyPill()
        library.deleteEmptyAlbums(albums) { [weak self] outcome in
            self?.isDeletingEmpty = false
            self?.updateEmptyPill()
            if case .failed(let message) = outcome { self?.showFailure("Could not delete", message) }
        }
    }

    @objc private func deletePicked() {
        guard let (plan, snapshot) = removal else { return }
        guard !isShared else {
            return confirmShared(SharedWarning.question(albums: plan.albums.count), plan.albumsAction, from: deleteButton) { [weak self] in
                self?.delete(plan, in: snapshot, includingItems: false)
            }
        }
        confirm(plan, from: deleteButton) { [weak self] in self?.delete(plan, in: snapshot, includingItems: $0) }
    }

    private func delete(_ plan: AlbumRemoval, in snapshot: AlbumsSnapshot, includingItems: Bool) {
        library.deleteAlbums(plan, in: snapshot, includingItems: includingItems) { [weak self] outcome in
            switch outcome {
            case .done: self?.endPicking()
            case .cancelled: break
            case .failed(let message): self?.showFailure("Could not delete", message)
            }
        }
    }
}

// MARK: - Collection view

extension AlbumsViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].albums.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: AlbumCell.reuseID, for: indexPath)
        if let cell = cell as? AlbumCell, let album = album(at: indexPath) { cell.configure(album) }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        let view = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: AlbumHeaderView.reuseID,
                                                                   for: indexPath)
        if let header = view as? AlbumHeaderView {
            header.title.text = sections[indexPath.section].title
            header.margin = layout.style.margin
        }
        return view
    }

    /// As in the photo grid, a cover loads exactly while its cell is on screen.
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        guard let cell = cell as? AlbumCell, let album = album(at: indexPath) else { return }
        syncTick(cell, album)
        load(cell, album, in: collectionView)
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        (cell as? AlbumCell)?.stopLoading()
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        picked == nil || album(at: indexPath)?.canDelete == true
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard let album = album(at: indexPath) else { return }
        guard picked != nil else {
            // Two quick taps would open it twice.
            guard navigationController?.topViewController === self else { return }
            zoom.end()
            let screen = GridViewController(library: library, thumbnails: thumbnails, scope: .album(album.id), title: album.title)
            navigationController?.pushViewController(screen, animated: true)
            return
        }
        guard album.canDelete else { return }
        if picked?.remove(album.id) == nil { picked?.insert(album.id) }
        updatePicking()
    }

    /// The grid is already where the zoom is going, so a scroll can take over at once.
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { zoom.end() }

    // The scroll view still reports that it is moving inside these two, so look again one turn later.
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { DispatchQueue.main.async { [weak self] in self?.applyIfIdle() } }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        DispatchQueue.main.async { [weak self] in self?.applyIfIdle() }
    }
}

// MARK: - Sweeping

extension AlbumsViewController: SweepPicking {
    var isPicking: Bool { picked != nil }

    private func index(of path: IndexPath) -> Int {
        sections[..<path.section].reduce(path.item) { $0 + $1.albums.count }
    }

    func pickable(at point: CGPoint) -> Int? {
        guard library.allowsChanges, let path = grid.indexPathForItem(at: point), album(at: path)?.canDelete == true else { return nil }
        return index(of: path)
    }

    func item(near point: CGPoint) -> Int? {
        layout.geometry.item(near: point).map { index(of: IndexPath(item: $0.row, section: $0.section)) }
    }

    func beginSweep(at index: Int) -> Bool {
        beginPicking()
        beforeSweep = picked
        return picked?.contains(sections.flatMap(\.albums)[index].id) != true
    }

    /// Albums from iOS are passed over, as nobody can delete those.
    func sweep(_ change: Sweep.Change, adds: Bool) {
        guard var next = picked, let before = beforeSweep else { return }
        let albums = sections.flatMap(\.albums)
        let set = { (index: Int, isPicked: Bool) in
            guard albums[index].canDelete else { return }
            if isPicked { next.insert(albums[index].id) } else { next.remove(albums[index].id) }
        }
        for run in change.entered { run.forEach { set($0, adds) } }
        for run in change.left { run.forEach { set($0, before.contains(albums[$0].id)) } }
        picked = next
        updatePicking()
    }

    func endSweep() {
        beforeSweep = nil
        applyIfIdle()
    }
}

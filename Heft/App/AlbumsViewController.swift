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

/// Every album as a cover with its totals. The user's own can be picked and deleted together.
final class AlbumsViewController: UIViewController {
    private struct Section {
        let title: String
        let albums: [Album]
    }

    private static let margin: CGFloat = 16
    private static let spacing: CGFloat = 14
    /// Covers get at least this wide, and there are never fewer than two in a row.
    private static let leastSide: CGFloat = 165

    private let library: Library
    private let thumbnails: Thumbnails
    private let layout = UICollectionViewFlowLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let sortPill = UIButton(type: .system)
    /// Deletes every empty album. There only while there are some.
    private let emptyPill = UIButton(type: .system)
    private lazy var bar = PillBar([sortPill, emptyPill])
    private let titleView = TitleView("Albums")
    private let stateView = StateView()
    private let pickedLabel = UILabel.selectionTotal()
    private lazy var deleteButton = UIBarButtonItem(barButtonSystemItem: .trash, target: self, action: #selector(deletePicked))
    private lazy var selectButton = UIBarButtonItem(title: "Select", style: .plain, target: self, action: #selector(beginPicking))
    private lazy var cancelButton = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(endPicking))
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    private var shown: AlbumsSnapshot?
    private var sections: [Section] = []
    private var isOnScreen = false
    private var isDeletingEmpty = false
    /// Ids of the picked albums. Nil unless the user is picking.
    private var picked: Set<String>? {
        didSet { if picked != oldValue { removal = nil } }
    }
    /// What deleting the picked albums would do, and the snapshot that says so. Nil until it is worked out.
    private var removal: (plan: AlbumRemoval, snapshot: AlbumsSnapshot)?

    private var pixelSide: Int { Int((layout.itemSize.width * max(1, traitCollection.displayScale)).rounded()) }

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
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        isOnScreen = true
        applyIfIdle()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isOnScreen = false
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        sizeCells()
    }

    private func setUpBars() {
        titleView.install(in: navigationItem, isPad: traitCollection.userInterfaceIdiom == .pad)
        navigationItem.backButtonTitle = "Albums"
        navigationItem.backButtonDisplayMode = .minimal
        updateSortMenu()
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

    private func setUpGrid() {
        layout.minimumInteritemSpacing = Self.spacing
        layout.minimumLineSpacing = 18
        layout.sectionInset = UIEdgeInsets(top: 0, left: Self.margin, bottom: 20, right: Self.margin)
        layout.sectionInsetReference = .fromSafeArea
        grid.backgroundColor = .systemBackground
        grid.dataSource = self
        grid.delegate = self
        grid.alwaysBounceVertical = true
        grid.register(AlbumCell.self, forCellWithReuseIdentifier: AlbumCell.reuseID)
        grid.register(AlbumHeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                      withReuseIdentifier: AlbumHeaderView.reuseID)
        grid.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:))))
    }

    private func setUpConstraints() {
        for item in [grid, bar, stateView] as [UIView] {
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
            stateView.topAnchor.constraint(equalTo: safe.topAnchor),
            stateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            stateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            stateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    private func sizeCells() {
        let width = view.safeAreaLayoutGuide.layoutFrame.width - 2 * Self.margin
        guard width > 0 else { return }
        let columns = max(2, ((width + Self.spacing) / (Self.leastSide + Self.spacing)).rounded(.down))
        let side = ((width - Self.spacing * (columns - 1)) / columns).rounded(.down)
        let size = CGSize(width: side, height: side + AlbumCell.textHeight)
        guard size != layout.itemSize else { return }
        layout.itemSize = size
        layout.headerReferenceSize = CGSize(width: width, height: AlbumHeaderView.height)
        loadVisible()
    }

    @objc private func textSizeChanged() { sizeCells() }

    // MARK: Snapshots

    /// New albums wait while the user is scrolling, and while nobody can see this screen. A new sort does not
    /// wait for the grid to stop.
    @objc private func applyIfIdle() {
        guard isOnScreen, let next = library.albums else { return }
        let looksNew = shown?.revision != next.revision
        guard looksNew || shown?.assets !== next.assets else { return }
        let isAsked = shown?.sort != next.sort
        guard isAsked || !(grid.isDragging || grid.isDecelerating) else { return }
        shown = next
        sections = [
            Section(title: "My Albums", albums: next.shelf.user),
            Section(title: "From iOS", albums: next.shelf.automatic),
        ].filter { !$0.albums.isEmpty }
        picked?.formIntersection(next.shelf.user.filter(\.canDelete).map(\.id))
        if looksNew {
            grid.reloadData()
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
        } else {
            stateView.show(.init(symbol: "rectangle.stack", title: "No albums",
                                 detail: "Albums you make in Photos show up here."))
        }
    }

    private func updateButtons() {
        updateEmptyPill()
        let canPick = shown?.shelf.user.contains(where: \.canDelete) ?? false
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

    private func load(_ cell: AlbumCell, _ album: Album) {
        cell.stopLoading()
        guard let shown = shown, let cover = album.cover else { return }
        let item = shown.items[Int(cover)]
        cell.token = thumbnails.load(item, in: shown.assets, pixelSide: pixelSide, fast: false) { [weak cell] in cell?.show($0) }
    }

    private func forEachVisibleCell(_ body: (AlbumCell, Album) -> Void) {
        for path in grid.indexPathsForVisibleItems {
            if let cell = grid.cellForItem(at: path) as? AlbumCell, let album = album(at: path) { body(cell, album) }
        }
    }

    private func loadVisible() { forEachVisibleCell { load($0, $1) } }

    // MARK: Picking

    @objc private func pressed(_ press: UILongPressGestureRecognizer) {
        guard press.state == .began, let path = grid.indexPathForItem(at: press.location(in: grid)),
              let album = album(at: path), album.canDelete else { return }
        haptic.impactOccurred()
        beginPicking()
        picked?.insert(album.id)
        updatePicking()
    }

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
        confirm(plan, from: deleteButton) { [weak self] includingItems in
            self?.library.deleteAlbums(plan, in: snapshot, includingItems: includingItems) { [weak self] outcome in
                switch outcome {
                case .done: self?.endPicking()
                case .cancelled: break
                case .failed(let message): self?.showFailure("Could not delete", message)
                }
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
        (view as? AlbumHeaderView)?.title.text = sections[indexPath.section].title
        return view
    }

    /// As in the photo grid, a cover loads exactly while its cell is on screen.
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        guard let cell = cell as? AlbumCell, let album = album(at: indexPath) else { return }
        syncTick(cell, album)
        load(cell, album)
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
            let screen = GridViewController(library: library, thumbnails: thumbnails, scope: .album(album.id), title: album.title)
            navigationController?.pushViewController(screen, animated: true)
            return
        }
        guard album.canDelete else { return }
        if picked?.remove(album.id) == nil { picked?.insert(album.id) }
        updatePicking()
    }

    // The scroll view still reports that it is moving inside these two, so look again one turn later.
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { DispatchQueue.main.async { [weak self] in self?.applyIfIdle() } }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        DispatchQueue.main.async { [weak self] in self?.applyIfIdle() }
    }
}

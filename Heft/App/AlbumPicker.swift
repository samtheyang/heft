import Photos
import UIKit

/// Lists the user's albums, and a new one, to put items in.
final class AlbumPicker: UITableViewController {
    private let library: Library
    private let thumbnails: Thumbnails
    private let snapshot: Snapshot
    private let items: [MediaItem]
    private let onAdded: () -> Void
    private var albums: [Album] = []

    /// `onAdded` runs once the items are in an album. Nothing is downloaded for it.
    static func show(for items: [MediaItem], in snapshot: Snapshot, of library: Library, thumbnails: Thumbnails,
                     from presenter: UIViewController, onAdded: @escaping () -> Void = {}) {
        let picker = AlbumPicker(library, thumbnails, snapshot, items, onAdded)
        let sheet = UINavigationController(rootViewController: picker)
        sheet.overrideUserInterfaceStyle = presenter.overrideUserInterfaceStyle
        sheet.sheetPresentationController?.detents = [.medium(), .large()]
        sheet.sheetPresentationController?.prefersGrabberVisible = true
        presenter.present(sheet, animated: true, completion: nil)
    }

    private init(_ library: Library, _ thumbnails: Thumbnails, _ snapshot: Snapshot, _ items: [MediaItem], _ onAdded: @escaping () -> Void) {
        self.library = library
        self.thumbnails = thumbnails
        self.snapshot = snapshot
        self.items = items
        self.onAdded = onAdded
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Add to Album"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(close))
        tableView.rowHeight = 60
        tableView.register(AlbumRow.self, forCellReuseIdentifier: AlbumRow.reuseID)
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: Library.albumsDidChange, object: library)
        reload()
    }

    @objc private func reload() {
        let open = snapshot.album?.id
        albums = library.albums?.shelf.user.filter { $0.edits.contains(.add) && $0.id != open } ?? []
        tableView.reloadData()
    }

    @objc private func close() { dismiss(animated: true, completion: nil) }

    override func numberOfSections(in tableView: UITableView) -> Int { albums.isEmpty ? 1 : 2 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { section == 0 ? 1 : albums.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: AlbumRow.reuseID, for: indexPath)
        guard let row = cell as? AlbumRow else { return cell }
        guard indexPath.section == 1, let shown = library.albums else {
            row.show("New Album", nil)
            return row
        }
        let album = albums[indexPath.row]
        row.show(album.title, Labels.count(album.members.count))
        if let cover = album.cover {
            let side = Int(AlbumRow.side * max(1, traitCollection.displayScale))
            row.token = thumbnails.load(shown.items[Int(cover)], in: shown.assets, pixelSide: side, fast: false) { [weak row] event in
                if case .image(let image) = event { row?.cover.image = image }
            }
        }
        return row
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == 1 else { return askForTitle() }
        library.add(items, in: snapshot, to: albums[indexPath.row]) { [weak self] in self?.finish($0) }
    }

    private func askForTitle() {
        let alert = UIAlertController(title: "New Album", message: nil, preferredStyle: .alert)
        alert.addTextField {
            $0.placeholder = "Title"
            $0.autocapitalizationType = .words
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let typed = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self.library.makeAlbum(typed.isEmpty ? "Untitled Album" : typed, holding: self.items, in: self.snapshot) { [weak self] in
                self?.finish($0)
            }
        })
        present(alert, animated: true, completion: nil)
    }

    private func finish(_ outcome: Library.Outcome) {
        switch outcome {
        case .done:
            dismiss(animated: true, completion: nil)
            onAdded()
        case .cancelled: break
        case .failed(let message): showFailure("Could not add to album", message)
        }
    }
}

private final class AlbumRow: UITableViewCell {
    static let reuseID = "AlbumRow"
    static let side: CGFloat = 44

    let cover = UIImageView()
    var token: Thumbnails.Token?
    private let name = UILabel()
    private let count = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        cover.contentMode = .scaleAspectFill
        cover.clipsToBounds = true
        cover.layer.cornerRadius = 6
        cover.backgroundColor = .tertiarySystemFill
        name.font = .preferredFont(forTextStyle: .body)
        count.font = .preferredFont(forTextStyle: .footnote)
        count.textColor = .secondaryLabel
        let text = UIStackView(arrangedSubviews: [name, count])
        text.axis = .vertical
        let row = UIStackView(arrangedSubviews: [cover, text])
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            cover.widthAnchor.constraint(equalToConstant: Self.side),
            cover.heightAnchor.constraint(equalToConstant: Self.side),
            row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            row.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    override func prepareForReuse() {
        super.prepareForReuse()
        token?.cancel()
        token = nil
        cover.image = nil
    }

    /// Without a count it is the row that makes a new album.
    func show(_ title: String, _ detail: String?) {
        name.text = title
        name.textColor = detail == nil ? tintColor : .label
        count.text = detail
        count.isHidden = detail == nil
        cover.contentMode = detail == nil ? .center : .scaleAspectFill
        cover.image = detail == nil ? UIImage(systemName: "plus") : nil
        accessibilityLabel = [title, detail].compactMap { $0 }.joined(separator: ", ")
    }
}

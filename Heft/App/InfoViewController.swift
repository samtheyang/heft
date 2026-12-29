import Photos
import UIKit

/// Everything known about one item, down to the size of each file behind it.
final class InfoViewController: UITableViewController {
    private struct Group {
        let title: String?
        let rows: [(name: String, value: String)]
    }

    private let item: MediaItem
    private let asset: PHAsset
    private var groups: [Group] = []

    init(item: MediaItem, asset: PHAsset) {
        self.item = item
        self.asset = asset
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Info"
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
        tableView.allowsSelection = false
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        let item = self.item, asset = self.asset
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let files = PHAssetResource.assetResources(for: asset).map { file in
                (type: file.type, name: file.originalFilename, bytes: AssetFiles.fileBytes(file))
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.groups = Self.describe(item, asset, files)
                self.tableView.reloadData()
            }
        }
    }

    @objc private func close() { dismiss(animated: true, completion: nil) }

    private static func describe(_ item: MediaItem, _ asset: PHAsset,
                                 _ files: [(type: PHAssetResourceType, name: String, bytes: Int64?)]) -> [Group] {
        let isLive = asset.mediaSubtypes.contains(.photoLive)
        let original = files.first { $0.type == .photo || $0.type == .video } ?? files.first
        var about: [(name: String, value: String)] = [
            ("Name", original?.name ?? "Unknown"),
            ("Kind", item.kind == .video ? "Video" : isLive ? "Live Photo" : "Photo"),
            ("Date", item.created.map { DateFormatter.localizedString(from: $0, dateStyle: .long, timeStyle: .medium) } ?? "No date"),
        ]
        if asset.pixelWidth > 0 {
            let megapixels = Double(asset.pixelWidth) * Double(asset.pixelHeight) / 1_000_000
            about.append(("Dimensions", "\(asset.pixelWidth) × \(asset.pixelHeight)"))
            about.append(("Megapixels", String(format: "%.1f MP", locale: .current, megapixels)))
        }
        if item.kind == .video { about.append(("Length", Labels.length(item.duration))) }

        let sizes = files.compactMap { $0.bytes }
        var rows = files.map { (name: name(of: $0.type), value: $0.bytes.map { Labels.bytes($0) } ?? "Unknown size") }
        rows.append((name: "Total", value: sizes.isEmpty ? "Unknown size" : Labels.bytes(sizes.reduce(0, +))))
        return [Group(title: nil, rows: about), Group(title: "Files", rows: rows)]
    }

    private static func name(of type: PHAssetResourceType) -> String {
        switch type {
        case .photo: return "Original photo"
        case .video: return "Original video"
        case .audio: return "Audio"
        case .alternatePhoto: return "Alternate photo"
        case .fullSizePhoto: return "Edited photo"
        case .fullSizeVideo: return "Edited video"
        case .adjustmentData: return "Edit data"
        case .adjustmentBasePhoto: return "Photo before edits"
        case .adjustmentBaseVideo: return "Video before edits"
        case .pairedVideo: return "Live Photo video"
        case .fullSizePairedVideo: return "Edited Live Photo video"
        case .adjustmentBasePairedVideo: return "Live Photo video before edits"
        default: return "Other file"
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { groups.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { groups[section].rows.count }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { groups[section].title }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
        let row = groups[indexPath.section].rows[indexPath.row]
        var content = UIListContentConfiguration.valueCell()
        content.text = row.name
        content.secondaryText = row.value
        cell.contentConfiguration = content
        return cell
    }
}

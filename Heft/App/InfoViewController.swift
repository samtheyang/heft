import CoreLocation
import MapKit
import Photos
import UIKit

/// Everything known about one item, down to the size of each file behind it.
final class InfoViewController: UITableViewController {
    private struct Group {
        let title: String?
        let rows: [(name: String, value: String)]
        /// Where the item was taken. Such a group has a map and the name of the place instead of `rows`.
        var place: CLLocation?
    }

    private let item: MediaItem
    private let asset: PHAsset
    private var groups: [Group] = []
    private let geocoder = CLGeocoder()
    /// The coordinates, until the name of the place is known.
    private var placeName = ""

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
                self.findPlaceName()
            }
        }
    }

    private func findPlaceName() {
        guard let place = groups.compactMap(\.place).first else { return }
        geocoder.reverseGeocodeLocation(place) { [weak self] found, _ in
            guard let self = self, let mark = found?.first else { return }
            var parts: [String] = []
            for part in [mark.subLocality, mark.locality, mark.administrativeArea, mark.country].compactMap({ $0 }) where !parts.contains(part) {
                parts.append(part)
            }
            guard !parts.isEmpty, let section = self.groups.firstIndex(where: { $0.place != nil }) else { return }
            self.placeName = parts.joined(separator: ", ")
            self.tableView.reloadRows(at: [IndexPath(row: 1, section: section)], with: .none)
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
        let place = asset.location.map { Group(title: "Location", rows: [], place: $0) }
        return [Group(title: nil, rows: about), place, Group(title: "Files", rows: rows)].compactMap { $0 }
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

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        groups[section].place == nil ? groups[section].rows.count : 2
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { groups[section].title }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if let place = groups[indexPath.section].place {
            if indexPath.row == 0 { return MapCell(place) }
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            var content = cell.defaultContentConfiguration()
            content.text = placeName.isEmpty ? place.coordinate.text : placeName
            cell.contentConfiguration = content
            cell.accessoryType = .disclosureIndicator
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
        cell.selectionStyle = .none
        let row = groups[indexPath.section].rows[indexPath.row]
        var content = UIListContentConfiguration.valueCell()
        content.text = row.name
        content.secondaryText = row.value
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        groups[indexPath.section].place != nil
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let place = groups[indexPath.section].place else { return }
        let pin = MKMapItem(placemark: MKPlacemark(coordinate: place.coordinate))
        pin.name = placeName.isEmpty ? place.coordinate.text : placeName
        pin.openInMaps()
    }
}

private extension CLLocationCoordinate2D {
    var text: String { String(format: "%.4f, %.4f", locale: .current, latitude, longitude) }
}

/// A still map with a pin. Tapping it is up to the table.
private final class MapCell: UITableViewCell {
    init(_ place: CLLocation) {
        super.init(style: .default, reuseIdentifier: nil)
        let map = MKMapView()
        map.isUserInteractionEnabled = false
        map.isAccessibilityElement = true
        map.accessibilityLabel = "Map"
        map.region = MKCoordinateRegion(center: place.coordinate, latitudinalMeters: 1500, longitudinalMeters: 1500)
        let pin = MKPointAnnotation()
        pin.coordinate = place.coordinate
        map.addAnnotation(pin)
        map.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(map)
        let height = map.heightAnchor.constraint(equalToConstant: 170)
        // The table sets a height of its own for a moment.
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([
            height,
            map.topAnchor.constraint(equalTo: contentView.topAnchor),
            map.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            map.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            map.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }
}

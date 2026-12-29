import Photos
import UIKit

/// Copies originals to a temporary folder, from iCloud when needed, then opens the share sheet.
/// It lives as long as the overlay it shows and the request it runs.
@MainActor
final class ShareExporter {
    nonisolated private static let root = FileManager.default.temporaryDirectory.appendingPathComponent("Share", isDirectory: true)

    /// A share cut short by the app closing can leave gigabytes behind.
    static func removeLeftovers() {
        DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: root) }
    }

    static func share(_ items: [MediaItem], in snapshot: Snapshot, from presenter: UIViewController,
                      source: UIPopoverPresentationControllerSourceItem) {
        let exporter = ShareExporter(items, snapshot, presenter, source)
        exporter.overlay.onCancel = { exporter.stop() }
        exporter.overlay.cover(presenter.view)
        exporter.exportNext()
    }

    private let items: [MediaItem]
    private let snapshot: Snapshot
    private weak var presenter: UIViewController?
    private let source: UIPopoverPresentationControllerSourceItem
    private let folder = ShareExporter.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private let overlay = ExportOverlay()
    // Main thread only from here on.
    private var files: [URL] = []
    private var isStopped = false
    private var request: PHAssetResourceDataRequestID = PHInvalidAssetResourceDataRequestID

    private init(_ items: [MediaItem], _ snapshot: Snapshot, _ presenter: UIViewController,
                 _ source: UIPopoverPresentationControllerSourceItem) {
        self.items = items
        self.snapshot = snapshot
        self.presenter = presenter
        self.source = source
    }

    private func exportNext() {
        let index = files.count
        guard index < items.count else { return openShareSheet() }
        report(0, index)
        let item = items[index], snapshot = self.snapshot
        // Each file gets its own folder, because two photos can share a name.
        let folder = self.folder.appendingPathComponent("\(index)", isDirectory: true)
        DispatchQueue.global(qos: .userInitiated).async {
            guard let current = AssetFiles.current(of: snapshot.assets.asset(for: item)) else {
                return DispatchQueue.main.async { self.finish(index, nil, reason(for: nil)) }
            }
            let url = folder.appendingPathComponent(current.name)
            let sink: FileSink
            do {
                sink = try FileSink(url)
            } catch {
                return DispatchQueue.main.async { self.finish(index, nil, reason(for: error)) }
            }
            let size = AssetFiles.fileBytes(current.file) ?? 0
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            // Only called for a download. For a file already here the bytes written tell the progress.
            options.progressHandler = { progress in
                DispatchQueue.main.async { self.report(progress, index) }
            }
            let request = PHAssetResourceManager.default().requestData(for: current.file, options: options, dataReceivedHandler: { data in
                sink.write(data)
                let written = sink.written
                guard size > 0 else { return }
                DispatchQueue.main.async { self.report(min(1, Double(written) / Double(size)), index) }
            }, completionHandler: { error in
                let failure: Error? = error ?? sink.close()
                DispatchQueue.main.async { self.finish(index, url, failure.map { reason(for: $0) }) }
            })
            DispatchQueue.main.async {
                if self.isStopped {
                    PHAssetResourceManager.default().cancelDataRequest(request)
                } else if self.files.count == index {
                    self.request = request
                }
            }
        }
    }

    private func report(_ progress: Double, _ index: Int) {
        guard !isStopped, files.count == index else { return }
        overlay.show(item: index + 1, of: items.count, progress: (Double(index) + progress) / Double(items.count))
    }

    private func finish(_ index: Int, _ url: URL?, _ failure: String?) {
        guard !isStopped, files.count == index else { return }
        if let url = url, failure == nil {
            files.append(url)
            exportNext()
        } else {
            stop()
            presenter?.showFailure("Could not prepare item \(index + 1) of \(items.count)", failure ?? reason(for: nil))
        }
    }

    private func stop() {
        guard !isStopped else { return }
        isStopped = true
        if request != PHInvalidAssetResourceDataRequestID { PHAssetResourceManager.default().cancelDataRequest(request) }
        overlay.uncover()
        removeFolder()
    }

    private func removeFolder() {
        let folder = self.folder
        DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: folder) }
    }

    private func openShareSheet() {
        overlay.uncover()
        guard let presenter = presenter else { return removeFolder() }
        let sheet = UIActivityViewController(activityItems: files, applicationActivities: nil)
        sheet.popoverPresentationController?.sourceItem = source
        // Runs for every tapped activity. Only a finished or dismissed sheet is done with the files.
        sheet.completionWithItemsHandler = { [weak sheet] activity, completed, _, _ in
            if completed || activity == nil || sheet?.presentingViewController == nil { self.removeFolder() }
        }
        presenter.present(sheet, animated: true, completion: nil)
    }
}

/// Writes one file as its data arrives. Photos calls back on one queue at a time per request.
private final class FileSink {
    private(set) var written: Int64 = 0
    private let handle: FileHandle
    private var failure: Error?

    init(_ url: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: nil)
        try Data().write(to: url)
        handle = try FileHandle(forWritingTo: url)
    }

    func write(_ data: Data) {
        guard failure == nil else { return }
        do {
            try handle.write(contentsOf: data)
            written += Int64(data.count)
        } catch {
            failure = error
        }
    }

    /// Returns what went wrong, if anything did.
    func close() -> Error? {
        do { try handle.close() } catch { failure = failure ?? error }
        return failure
    }
}

private final class ExportOverlay: UIView {
    var onCancel: (() -> Void)?
    private let label = UILabel()
    private let line = UIProgressView(progressViewStyle: .default)

    init() {
        super.init(frame: .zero)
        backgroundColor = UIColor(white: 0, alpha: 0.35)
        accessibilityViewIsModal = true
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        let cancel = UIButton(type: .system)
        cancel.setTitle("Cancel", for: .normal)
        cancel.titleLabel?.font = .preferredFont(forTextStyle: .body)
        cancel.addTarget(self, action: #selector(tapped), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [label, line, cancel])
        stack.axis = .vertical
        stack.spacing = 14
        let card = UIView()
        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = 18
        for view in [stack, card] as [UIView] { view.translatesAutoresizingMaskIntoConstraints = false }
        card.addSubview(stack)
        addSubview(card)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 270),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    func show(item: Int, of total: Int, progress: Double) {
        label.text = total == 1 ? "Preparing" : "Preparing \(item) of \(total)"
        // Download and copy both report. The bar follows whichever is further.
        line.progress = max(line.progress, Float(progress))
    }

    func cover(_ view: UIView) {
        frame = view.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(self)
    }

    /// Dropping the closure also lets go of the exporter it holds.
    func uncover() {
        onCancel = nil
        removeFromSuperview()
    }

    @objc private func tapped() { onCancel?() }
}

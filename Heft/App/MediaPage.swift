import AVFoundation
import Photos
import UIKit

/// One request to Photos. A page holds the current one, and events from any other are ignored.
final class Load {
    fileprivate var request: PHImageRequestID = PHInvalidImageRequestID

    fileprivate func cancel() {
        if request != PHInvalidImageRequestID { PHImageManager.default().cancelImageRequest(request) }
    }
}

/// What photo and video pages share: a thumbnail that is there from the start, and the state of the real thing.
class MediaPage: UIViewController {
    /// The item's place in the viewer's timeline.
    let flat: Int
    let item: MediaItem
    let asset: PHAsset
    let imageView = UIImageView()
    var onTap: (() -> Void)?
    /// The item that a swipe from `flat` would lead to, one step forward or back.
    var neighbor: ((_ flat: Int, _ step: Int) -> Int?)?
    /// True while a drag means something other than closing the viewer.
    var refusesDismiss: Bool { false }
    /// False once the page has put its own image in `imageView`.
    var showsPoster = true

    private(set) var state = LoadState.opening {
        didSet { if state != oldValue { pill.show(state, bytes: downloadBytes) } }
    }
    private(set) var load: Load?
    private let pill = DownloadPill()
    private var poster: Thumbnails.Token?
    /// Loads the thumbnail of any item in the viewer's timeline. A fast one never waits for iCloud.
    let loadThumbnail: (_ flat: Int, _ fast: Bool, _ handler: @escaping (Thumbnails.Event) -> Void) -> Thumbnails.Token
    private(set) lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tapped))

    init(snapshot: Snapshot, flat: Int, thumbnails: Thumbnails, thumbnailSide: Int) {
        let item = snapshot.timeline[flat]
        self.flat = flat
        self.item = item
        asset = snapshot.assets.asset(for: item)
        loadThumbnail = { thumbnails.load(snapshot.timeline[$0], in: snapshot.assets, pixelSide: thumbnailSide, fast: $1, handler: $2) }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    deinit {
        load?.cancel()
        poster?.cancel()
    }

    /// An edited item or a Live Photo is several files, and only some of them are downloaded.
    /// Its total would promise more than arrives, so no bytes are shown for those.
    private var downloadBytes: Int64? {
        asset.mediaSubtypes.contains(.photoLive) || asset.hasAdjustments ? nil : item.bytes
    }

    /// Where the media sits when not zoomed. Known before any image is, so nothing moves later.
    var fittedRect: CGRect {
        guard asset.pixelWidth > 0, asset.pixelHeight > 0, !view.bounds.isEmpty else { return view.bounds }
        return AVMakeRect(aspectRatio: CGSize(width: asset.pixelWidth, height: asset.pixelHeight), insideRect: view.bounds)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = item.kind == .video ? "Video" : "Photo"
        view.addGestureRecognizer(tap)
        pill.onRetry = { [weak self] in self?.startLoading() }
        poster = loadThumbnail(flat, false) { [weak self] event in
            guard case .image(let image) = event, let self = self, self.showsPoster else { return }
            self.showPoster(image)
        }
    }

    func showPoster(_ image: UIImage) { imageView.image = image }

    /// Call after adding the page's own views, so the pill ends up on top. `gap` is the room for them below it.
    func addPill(above gap: CGFloat = 72) {
        pill.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pill)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            pill.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            pill.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -gap),
            pill.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -32),
        ])
    }

    @objc private func tapped() { onTap?() }

    // MARK: For subclasses

    /// Starts, or after a failure restarts, the full quality load.
    func startLoading() {}

    /// The page has become the one the user is looking at.
    func settle() {}

    func setChromeHidden(_ isHidden: Bool) {}

    /// Replaces whatever is loading. Called on the main thread, like everything below.
    func begin(_ request: (Load) -> PHImageRequestID) {
        load?.cancel()
        let load = Load()
        self.load = load
        state.apply(.retry)
        load.request = request(load)
    }

    func report(_ event: LoadState.Event, from load: Load) {
        guard load === self.load else { return }
        state.apply(event)
    }

    /// Cancels the running load. `isReady` says whether what the page already shows is good enough.
    func stopLoading(isReady: Bool) {
        load?.cancel()
        load = nil
        state.apply(.retry)
        if isReady { state.apply(.finished) }
    }

    func fail(_ message: String) {
        stopLoading(isReady: false)
        state.apply(.error(message))
    }

    /// Photos calls this on a queue of its own.
    func progressHandler(for load: Load) -> PHAssetImageProgressHandler {
        return { [weak self] progress, error, _, _ in
            let event: LoadState.Event = error == nil ? .progress(progress) : .error(reason(for: error))
            DispatchQueue.main.async { [weak self] in self?.report(event, from: load) }
        }
    }
}

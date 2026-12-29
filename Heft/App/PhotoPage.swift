import Photos
import PhotosUI
import UIKit

/// A photo that zooms, and sharpens when zoomed past what was loaded.
final class PhotoPage: MediaPage, UIScrollViewDelegate, PHLivePhotoViewDelegate {
    private enum Job {
        case screen, detail, live
    }

    private static let longestSideCap: CGFloat = 6000

    private let scroll = UIScrollView()
    private let liveButton = UIButton(type: .system)
    private var liveView: PHLivePhotoView?
    /// What a retry should repeat.
    private var job = Job.screen
    private var hasScreenImage = false
    private var loadedSide: CGFloat = 0
    private var isChromeHidden = false

    override var refusesDismiss: Bool { scroll.zoomScale > scroll.minimumZoomScale + 0.01 }

    private var assetSide: CGFloat { CGFloat(max(asset.pixelWidth, asset.pixelHeight, 1)) }
    private var screenScale: CGFloat { max(1, traitCollection.displayScale) }
    /// Pixels along the longest side when the photo fits the screen. The page can load before it has a size.
    private var fittedSide: CGFloat {
        let side = max(fittedRect.width, fittedRect.height)
        return (side > 0 ? side : 900) * screenScale
    }
    private var isLive: Bool { asset.mediaSubtypes.contains(.photoLive) }

    override func viewDidLoad() {
        super.viewDidLoad()
        scroll.delegate = self
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.decelerationRate = .fast
        view.addSubview(scroll)
        scroll.addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        view.addGestureRecognizer(doubleTap)
        tap.require(toFail: doubleTap)
        if isLive { addLiveButton() }
        addPill()
        startLoading()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !hasScreenImage, load == nil { startLoading() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stopLoading(isReady: hasScreenImage)
        removeLiveView()
        scroll.zoomScale = scroll.minimumZoomScale
        job = .screen
    }

    // MARK: Loading

    override func startLoading() {
        switch job {
        case .screen: request(side: 2 * fittedSide, .opportunistic)
        case .detail: request(side: Self.longestSideCap, .highQualityFormat)
        case .live: requestLive()
        }
    }

    /// The asset's own shape, with its longest side at most `side` and never larger than the asset.
    private func target(side: CGFloat) -> CGSize {
        let factor = min(1, side / assetSide)
        return CGSize(width: max(1, (CGFloat(asset.pixelWidth) * factor).rounded()),
                      height: max(1, (CGFloat(asset.pixelHeight) * factor).rounded()))
    }

    private func request(side: CGFloat, _ mode: PHImageRequestOptionsDeliveryMode) {
        begin { load in
            let options = PHImageRequestOptions()
            options.deliveryMode = mode
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            options.progressHandler = progressHandler(for: load)
            return PHImageManager.default().requestImage(for: asset, targetSize: target(side: side), contentMode: .aspectFit,
                                                         options: options) { [weak self] image, info in
                let result = ResultInfo(info)
                guard let self = self, self.load === load, !result.isCancelled else { return }
                if let image = image { self.show(image, isDegraded: result.isDegraded) }
                guard !result.isDegraded else { return }
                if image != nil { self.hasScreenImage = true }
                self.report(image != nil ? .finished : .error(reason(for: result.error)), from: load)
            }
        }
    }

    /// Swaps the image inside the same frame, so zoom and position stay as they are.
    private func show(_ image: UIImage, isDegraded: Bool) {
        let side = max(image.size.width, image.size.height) * image.scale
        let shown = imageView.image.map { max($0.size.width, $0.size.height) * $0.scale } ?? 0
        // The first pass can be blurrier than the thumbnail already on screen.
        if isDegraded, side <= shown { return }
        showsPoster = false
        imageView.image = image
        loadedSide = side
    }

    private func sharpenIfNeeded() {
        let needed = scroll.zoomScale * fittedSide
        let best = min(assetSide, Self.longestSideCap)
        guard hasScreenImage, state == .ready, needed > loadedSide * 1.1, loadedSide < best * 0.98 else { return }
        job = .detail
        startLoading()
    }

    // MARK: Zoom

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard scroll.frame.size != view.bounds.size else { return }
        scroll.zoomScale = 1
        scroll.frame = view.bounds
        let fit = fittedRect
        imageView.frame = CGRect(origin: .zero, size: fit.size)
        scroll.contentSize = fit.size
        guard fit.width > 0, fit.height > 0 else { return }
        scroll.maximumZoomScale = max(3, 1.5 * assetSide / fittedSide, fillScale)
        centerContent()
    }

    /// The zoom at which the photo covers the screen.
    private var fillScale: CGFloat {
        let fit = fittedRect
        guard fit.width > 0, fit.height > 0 else { return 1 }
        return max(view.bounds.width / fit.width, view.bounds.height / fit.height)
    }

    private func centerContent() {
        let x = max(0, (scroll.bounds.width - scroll.contentSize.width) / 2)
        let y = max(0, (scroll.bounds.height - scroll.contentSize.height) / 2)
        scroll.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerContent() }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        if refusesDismiss {
            sharpenIfNeeded()
        } else if job == .detail, state != .ready {
            // Zoomed back out before the sharper image came. What is on screen is sharp enough.
            stopLoading(isReady: true)
        }
    }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        guard !refusesDismiss else { return scroll.setZoomScale(scroll.minimumZoomScale, animated: true) }
        let scale = min(max(fillScale, 2.5), scroll.maximumZoomScale)
        let size = CGSize(width: scroll.bounds.width / scale, height: scroll.bounds.height / scale)
        let point = tap.location(in: imageView)
        scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                               width: size.width, height: size.height), animated: true)
    }

    // MARK: Live Photo

    private func addLiveButton() {
        var look = UIButton.Configuration.gray()
        look.title = "LIVE"
        look.image = UIImage(systemName: "livephoto")
        look.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote)
        look.imagePadding = 4
        look.cornerStyle = .capsule
        look.buttonSize = .small
        look.baseForegroundColor = .white
        look.baseBackgroundColor = UIColor(white: 0.12, alpha: 0.8)
        liveButton.configuration = look
        liveButton.accessibilityLabel = "Play Live Photo"
        liveButton.alpha = isChromeHidden ? 0 : 1
        liveButton.addTarget(self, action: #selector(playLive), for: .touchUpInside)
        liveButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(liveButton)
        NSLayoutConstraint.activate([
            liveButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            liveButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
        ])
    }

    override func setChromeHidden(_ isHidden: Bool) {
        isChromeHidden = isHidden
        liveButton.alpha = isHidden ? 0 : 1
    }

    @objc private func playLive() {
        guard hasScreenImage, liveView == nil else { return }
        job = .live
        startLoading()
    }

    private func requestLive() {
        begin { load in
            let options = PHLivePhotoRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.progressHandler = progressHandler(for: load)
            let size = target(side: 2 * fittedSide)
            return PHImageManager.default().requestLivePhoto(for: asset, targetSize: size, contentMode: .aspectFit,
                                                             options: options) { [weak self] livePhoto, info in
                let result = ResultInfo(info)
                guard let self = self, self.load === load, !result.isCancelled, !result.isDegraded else { return }
                guard let livePhoto = livePhoto else { return self.report(.error(reason(for: result.error)), from: load) }
                self.report(.finished, from: load)
                self.play(livePhoto)
            }
        }
    }

    private func play(_ livePhoto: PHLivePhoto) {
        removeLiveView()
        let live = PHLivePhotoView(frame: imageView.bounds)
        live.contentMode = .scaleAspectFill
        live.livePhoto = livePhoto
        live.delegate = self
        imageView.addSubview(live)
        liveView = live
        live.startPlayback(with: .full)
    }

    func livePhotoView(_ livePhotoView: PHLivePhotoView, didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
        removeLiveView()
    }

    private func removeLiveView() {
        liveView?.delegate = nil
        liveView?.stopPlayback()
        liveView?.removeFromSuperview()
        liveView = nil
    }
}

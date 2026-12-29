import Photos
import UIKit

/// Thumbnails for every grid: what is on the device first, then iCloud for cells that stay on screen.
final class Thumbnails {
    enum Event {
        case image(UIImage)
        case downloading(Double)
        /// Nothing more will come, whether or not a sharp image did.
        case settled
    }

    /// One cell's load. No event arrives after `cancel()` or `.settled`.
    final class Token {
        fileprivate let manager: PHImageManager
        fileprivate var isLive = true
        fileprivate var isDownload = false
        /// The same picture at another size is already showing, so a rough one would be a step back.
        fileprivate var hasPreview = false
        fileprivate var request: PHImageRequestID = PHInvalidImageRequestID
        /// A step that has not started: the asset lookup, or the wait before a download.
        fileprivate var pending: DispatchWorkItem?

        fileprivate init(_ manager: PHImageManager) { self.manager = manager }

        func cancel() {
            guard isLive else { return }
            isLive = false
            pending?.cancel()
            pending = nil
            if request != PHInvalidImageRequestID { manager.cancelImageRequest(request) }
        }
    }

    private let manager = PHCachingImageManager()
    private let images = NSCache<NSString, UIImage>()
    /// Sizes that images are kept in, one for each column count that has been on screen.
    private var sides: Set<Int> = []
    private let lookups = DispatchQueue(label: "app.heft.lookups", qos: .userInteractive)
    private let prefetches = DispatchQueue(label: "app.heft.prefetch", qos: .userInitiated)

    /// Prefetching only helps when it asks for exactly what the cells ask for, so both use this.
    private let localOptions: PHImageRequestOptions = {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        return options
    }()
    private let fastOptions: PHImageRequestOptions = {
        let options = PHImageRequestOptions()
        options.deliveryMode = .fastFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        return options
    }()

    init() { images.totalCostLimit = 60_000_000 }

    func cached(_ item: MediaItem, pixelSide: Int) -> UIImage? { images.object(forKey: key(item, pixelSide)) }

    /// Main thread. `handler` runs there too, and may run before this returns.
    func load(_ item: MediaItem, in assets: Assets, pixelSide: Int, fast: Bool,
              handler: @escaping (Event) -> Void) -> Token {
        let token = Token(manager)
        if let image = cached(item, pixelSide: pixelSide) {
            handler(.image(image))
            settle(token, handler)
            return token
        }
        if let preview = nearest(item, to: pixelSide) {
            token.hasPreview = true
            handler(.image(preview))
        }
        if let asset = assets.readyAsset(for: item) {
            loadLocal(asset, key(item, pixelSide), pixelSide, fast, token, handler)
        } else {
            let lookup = DispatchWorkItem { [weak self] in
                let asset = assets.asset(for: item)
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, token.isLive else { return }
                    token.pending = nil
                    self.loadLocal(asset, self.key(item, pixelSide), pixelSide, fast, token, handler)
                }
            }
            token.pending = lookup
            lookups.async(execute: lookup)
        }
        return token
    }

    func startCaching(_ items: [MediaItem], in assets: Assets, pixelSide: Int) {
        prefetches.async { [manager, localOptions] in
            manager.startCachingImages(for: assets.assets(for: items), targetSize: Self.square(pixelSide),
                                       contentMode: .aspectFill, options: localOptions)
        }
    }

    func stopCaching(_ items: [MediaItem], in assets: Assets, pixelSide: Int) {
        prefetches.async { [manager, localOptions] in
            manager.stopCachingImages(for: assets.assets(for: items), targetSize: Self.square(pixelSide),
                                      contentMode: .aspectFill, options: localOptions)
        }
    }

    func stopAllCaching() {
        prefetches.async { [manager] in manager.stopCachingImagesForAllAssets() }
    }

    private func loadLocal(_ asset: PHAsset, _ key: NSString, _ side: Int, _ fast: Bool, _ token: Token,
                           _ handler: @escaping (Event) -> Void) {
        token.request = manager.requestImage(for: asset, targetSize: Self.square(side), contentMode: .aspectFill,
                                             options: fast ? fastOptions : localOptions) { [weak self] image, info in
            let result = ResultInfo(info)
            guard let self = self, token.isLive, !result.isCancelled else { return }
            if let image = image, !(result.isDegraded && token.hasPreview) { handler(.image(image)) }
            if fast {
                self.settle(token, handler)
            } else if let image = image, !result.isDegraded {
                self.keep(image, key, side)
                self.settle(token, handler)
            } else if !result.isDegraded || result.isInCloud, !token.isDownload {
                self.download(asset, key, side, showsRing: result.isInCloud, token, handler)
            }
        }
    }

    /// Waits a moment first, so cells that are only passing by never start a download.
    private func download(_ asset: PHAsset, _ key: NSString, _ side: Int, showsRing: Bool, _ token: Token,
                          _ handler: @escaping (Event) -> Void) {
        token.isDownload = true
        let start = DispatchWorkItem { [weak self] in
            guard let self = self, token.isLive else { return }
            token.pending = nil
            if showsRing { handler(.downloading(0)) }
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            options.progressHandler = { progress, _, _, _ in
                DispatchQueue.main.async { if token.isLive { handler(.downloading(progress)) } }
            }
            token.request = self.manager.requestImage(for: asset, targetSize: Self.square(side),
                                                      contentMode: .aspectFill, options: options) { [weak self] image, info in
                let result = ResultInfo(info)
                guard let self = self, token.isLive, !result.isCancelled else { return }
                if let image = image {
                    handler(.image(image))
                    if !result.isDegraded { self.keep(image, key, side) }
                }
                if !result.isDegraded { self.settle(token, handler) }
            }
        }
        token.pending = start
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: start)
    }

    private func settle(_ token: Token, _ handler: (Event) -> Void) {
        token.cancel()
        handler(.settled)
    }

    /// The kept image whose size is closest. A grid that changes its columns can show it right away.
    private func nearest(_ item: MediaItem, to side: Int) -> UIImage? {
        for other in sides.sorted(by: { abs($0 - side) < abs($1 - side) }) where other != side {
            if let image = cached(item, pixelSide: other) { return image }
        }
        return nil
    }

    private func keep(_ image: UIImage, _ key: NSString, _ side: Int) {
        sides.insert(side)
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        images.setObject(image, forKey: key, cost: Int(pixels) * 4)
    }

    /// The modified date is part of the key, or an edited photo would keep its old thumbnail.
    private func key(_ item: MediaItem, _ side: Int) -> NSString {
        "\(item.id)|\(item.modified?.timeIntervalSinceReferenceDate ?? 0)|\(side)" as NSString
    }

    private static func square(_ side: Int) -> CGSize { CGSize(width: side, height: side) }
}

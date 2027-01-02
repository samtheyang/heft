import AVFoundation
import Photos
import UIKit

/// The small pictures on the film reel of one video. They come from the lightest version of it that Photos has, and
/// do not wait for the player.
///
/// The closed reel first takes only key frames, which need no other frame to be decoded. Where those lie so far apart
/// that one of them fills several pictures, better ones follow.
@MainActor
final class ReelPictures {
    /// A new picture is there.
    var onChange: (() -> Void)?

    /// What a closed reel needs. Kept after the video has left the screen.
    private final class Film {
        struct Picture {
            /// The time that was asked for, and the one that came.
            let wanted: Double
            let actual: Double
            let image: CGImage
        }

        var pictures: [Picture] = []
        var failed: [Double] = []
    }

    private struct Job {
        let times: [Double]
        /// Nil for key frames only.
        let slack: Double?
        let isExact: Bool
    }

    private static let films: NSCache<NSString, Film> = {
        let cache = NSCache<NSString, Film>()
        cache.countLimit = 24
        return cache
    }()

    /// The reel on screen. Those of the videos next to it wait until it has everything.
    private static weak var front: ReelPictures?
    private static var waiting: [() -> Void] = []

    private let asset: PHAsset
    private let film: Film
    private let key: NSString
    private let pixels: CGFloat
    private var request = PHInvalidImageRequestID
    private var rough: AVAssetImageGenerator?
    private var exact: AVAssetImageGenerator?
    /// Every picture of a remote video is a download, so that one only gets what is on screen.
    private var isLocal = false
    private var exactImages: [Int: CGImage] = [:]
    private var exactRate = 0.0

    private var times: [Double] = []
    private var tile = 1.0
    private var frames: Range<Int> = 0..<0
    /// How many pictures are still to come from the running job.
    private var due = 0
    private static let batch = 6
    private static let most = 200

    init(asset: PHAsset, screenScale: CGFloat) {
        self.asset = asset
        key = "\(asset.nativeID)|\(asset.modificationDate?.timeIntervalSinceReferenceDate ?? 0)" as NSString
        film = Self.films.object(forKey: key) ?? Film()
        Self.films.setObject(film, forKey: key)
        pixels = min(screenScale, 2)
        requestLightVersion(isDownloadAllowed: false)
    }

    deinit {
        PHImageManager.default().cancelImageRequest(request)
        rough?.cancelAllCGImageGeneration()
        exact?.cancelAllCGImageGeneration()
    }

    // MARK: Where they come from

    private func requestLightVersion(isDownloadAllowed: Bool) {
        let options = PHVideoRequestOptions()
        options.deliveryMode = .fastFormat
        options.isNetworkAccessAllowed = isDownloadAllowed
        request = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { [weak self] video, _, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.request = PHInvalidImageRequestID
                if let video = video {
                    self.takeRough(from: video)
                } else if !isDownloadAllowed, self === Self.front {
                    // Only the video on screen is worth a download.
                    self.requestLightVersion(isDownloadAllowed: true)
                } else {
                    self.next()
                }
            }
        }
    }

    private func takeRough(from video: AVAsset) {
        rough = makeGenerator(video, height: 42)
        isLocal = (video as? AVURLAsset)?.url.isFileURL ?? true
        next()
    }

    /// The video that plays. Single frames have to come from this one, as a light version can have fewer.
    func use(_ video: AVAsset) {
        exact = makeGenerator(video, height: 54)
        exact?.requestedTimeToleranceBefore = .zero
        exact?.requestedTimeToleranceAfter = .zero
        if rough == nil { takeRough(from: video) } else { next() }
    }

    private func makeGenerator(_ video: AVAsset, height: CGFloat) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: video)
        generator.appliesPreferredTrackTransform = true
        // Zero leaves that side free. The pictures fill tiles that are higher than wide.
        generator.maximumSize = asset.pixelWidth > asset.pixelHeight
            ? CGSize(width: 0, height: height * pixels) : CGSize(width: height * pixels, height: 0)
        return generator
    }

    // MARK: What is wanted

    /// This reel is on screen now.
    func comeToFront() {
        Self.front = self
        if rough == nil, request == PHInvalidImageRequestID { requestLightVersion(isDownloadAllowed: true) }
        next()
    }

    /// The video has left the screen. Its single frames go, and the rest stays.
    func leave() {
        (exact, exactImages, frames) = (nil, [:], 0..<0)
    }

    /// Replaces what was wanted before. `tile` is how many seconds one picture stands for.
    func want(_ times: [Double], tile: Double) {
        (self.times, self.tile) = (times, tile)
        frames = 0..<0
        next()
    }

    func want(frames: Range<Int>, rate: Double) {
        if rate != exactRate { (exactImages, exactRate) = ([:], rate) }
        self.frames = frames
        next()
    }

    /// The picture for a frame, or the closest one there is until it comes.
    func image(for frame: Int, at seconds: Double, isOpen: Bool) -> CGImage? {
        let rough = film.pictures.min { abs($0.wanted - seconds) < abs($1.wanted - seconds) }
        guard isOpen, let near = exactImages.keys.min(by: { abs($0 - frame) < abs($1 - frame) }) else { return rough?.image }
        if let rough = rough, abs(rough.actual - seconds) * exactRate < Double(abs(near - frame)) { return rough.image }
        return exactImages[near]
    }

    // MARK: Making them

    private func next() {
        guard due == 0 else { return }
        if let front = Self.front, front !== self, front.hasWork {
            Self.waiting.append { [weak self] in self?.next() }
            return
        }
        guard let (job, generator) = nextJob() else {
            guard self === Self.front || Self.front == nil else { return }
            let others = Self.waiting
            Self.waiting = []
            others.forEach { $0() }
            return
        }
        due = job.times.count
        if !job.isExact {
            let slack = job.slack.map { CMTime(seconds: $0, preferredTimescale: 600) } ?? .positiveInfinity
            generator.requestedTimeToleranceBefore = slack
            generator.requestedTimeToleranceAfter = slack
        }
        // One call for several times goes through the video once, and is the quickest way there is.
        let times = job.times.map { NSValue(time: CMTime(seconds: $0, preferredTimescale: 60_000)) }
        generator.generateCGImagesAsynchronously(forTimes: times) { [weak self] wanted, image, actual, _, _ in
            DispatchQueue.main.async { [weak self] in
                self?.receive(image, wanted.seconds, actual.seconds, job)
            }
        }
    }

    private var hasWork: Bool { due > 0 || request != PHInvalidImageRequestID || nextJob() != nil }

    private func nextJob() -> (Job, AVAssetImageGenerator)? {
        if let exact = exact, !frames.isEmpty {
            // In order, because each frame is made from the ones before it.
            let missing = frames.filter { exactImages[$0] == nil }.prefix(Self.batch)
            if !missing.isEmpty { return (Job(times: missing.map { (Double($0) + 0.5) / exactRate }, slack: 0, isExact: true), exact) }
        }
        guard let rough = rough else { return nil }
        let times = isLocal ? self.times : Array(self.times.prefix(16)), close = tile * 0.4
        let fresh = times.filter { time in
            !film.pictures.contains { abs($0.wanted - time) < close } && !film.failed.contains { abs($0 - time) < close }
        }
        if !fresh.isEmpty { return (Job(times: Array(fresh.prefix(Self.batch)), slack: nil, isExact: false), rough) }
        let poor = times.filter { time in
            !film.failed.contains { abs($0 - time) < close }
                && film.pictures.first { abs($0.wanted - time) < close }.map { abs($0.actual - time) > tile * 0.75 } ?? false
        }
        return poor.isEmpty ? nil : (Job(times: Array(poor.prefix(Self.batch)), slack: tile / 2, isExact: false), rough)
    }

    private func receive(_ image: CGImage?, _ wanted: Double, _ actual: Double, _ job: Job) {
        if job.isExact {
            // The closest picture stands in for a frame that cannot be made, so it is not asked for again.
            let frame = Int(wanted * exactRate)
            exactImages[frame] = image ?? self.image(for: frame, at: wanted, isOpen: true)
            if exactImages[frame] == nil { frames = 0..<0 }
            if exactImages.count > Self.most { dropFarthest(from: frame) }
        } else if let image = image {
            film.pictures.removeAll { abs($0.wanted - wanted) < 0.001 || (job.slack != nil && abs($0.wanted - wanted) < tile * 0.4) }
            film.pictures.append(.init(wanted: wanted, actual: job.slack == nil ? actual : wanted, image: image))
        } else {
            film.failed.append(wanted)
        }
        onChange?()
        due -= 1
        next()
    }

    /// Only a long walk frame by frame gets here.
    private func dropFarthest(from frame: Int) {
        for far in exactImages.keys.sorted(by: { abs($0 - frame) > abs($1 - frame) }).prefix(Self.most / 4) { exactImages[far] = nil }
    }
}

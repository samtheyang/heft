import AVFoundation
import UIKit

/// The small pictures on a film reel. They are made while the reel is on screen, nearest to the playhead first.
@MainActor
final class ReelPictures {
    /// A new picture is there.
    var onChange: (() -> Void)?

    private struct Want {
        let frame: Int
        let seconds: Double
        let isExact: Bool
    }

    /// Any picture from around the right time will do while the reel is closed, and those come much faster.
    private let rough: AVAssetImageGenerator
    private let exact: AVAssetImageGenerator
    private var roughImages: [Int: CGImage] = [:]
    private var exactImages: [Int: CGImage] = [:]
    /// Never asked for twice.
    private var asked: (rough: Set<Int>, exact: Set<Int>) = ([], [])
    private var wants: [Want] = []
    private var running = 0
    private static let most = 200

    init(asset: AVAsset, screenScale: CGFloat) {
        let make = { () -> AVAssetImageGenerator in
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            let side = 110 * min(screenScale, 2)
            generator.maximumSize = CGSize(width: side, height: side)
            return generator
        }
        rough = make()
        exact = make()
        exact.requestedTimeToleranceBefore = .zero
        exact.requestedTimeToleranceAfter = .zero
    }

    deinit {
        rough.cancelAllCGImageGeneration()
        exact.cancelAllCGImageGeneration()
    }

    /// The picture for a frame, or the closest one there is until it comes.
    func image(for frame: Int) -> CGImage? {
        if let image = exactImages[frame] ?? roughImages[frame] { return image }
        var best: (distance: Int, image: CGImage)?
        for images in [roughImages, exactImages] {
            for (other, image) in images where abs(other - frame) < best?.distance ?? .max {
                best = (abs(other - frame), image)
            }
        }
        return best?.image
    }

    /// Replaces what was wanted before, so pictures that have scrolled past are never made.
    func want(_ frames: [(frame: Int, seconds: Double)], isExact: Bool, tolerance: Double) {
        let known = isExact ? asked.exact : asked.rough
        wants = frames.filter { !known.contains($0.frame) }.map { Want(frame: $0.frame, seconds: $0.seconds, isExact: isExact) }
        let slack = CMTime(seconds: tolerance, preferredTimescale: 600)
        rough.requestedTimeToleranceBefore = slack
        rough.requestedTimeToleranceAfter = slack
        next()
    }

    private func next() {
        // One is being made while the next one waits its turn, so the decoder never idles.
        while running < 2, !wants.isEmpty {
            let want = wants.removeFirst()
            if want.isExact { asked.exact.insert(want.frame) } else { asked.rough.insert(want.frame) }
            running += 1
            let time = NSValue(time: CMTime(seconds: want.seconds, preferredTimescale: 60_000))
            (want.isExact ? exact : rough).generateCGImagesAsynchronously(forTimes: [time]) { [weak self] _, image, _, _, _ in
                DispatchQueue.main.async { [weak self] in self?.receive(image, for: want) }
            }
        }
    }

    private func receive(_ image: CGImage?, for want: Want) {
        running -= 1
        if let image = image {
            if want.isExact { exactImages[want.frame] = image } else { roughImages[want.frame] = image }
            if exactImages.count > Self.most { dropFarthest(from: want.frame) }
            onChange?()
        }
        next()
    }

    /// Only a long walk frame by frame gets here. The closed reel never has this many pictures.
    private func dropFarthest(from frame: Int) {
        for far in exactImages.keys.sorted(by: { abs($0 - frame) > abs($1 - frame) }).prefix(Self.most / 4) {
            exactImages[far] = nil
            asked.exact.remove(far)
        }
    }
}

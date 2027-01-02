import AVFoundation
import Photos
import UIKit

/// A video with its own controls. It has a player only while it is the page on screen.
final class VideoPage: MediaPage {
    private static let audio = DispatchQueue(label: "app.heft.audio", qos: .userInitiated)
    /// Muting one video mutes the next.
    private static var isMuted = false

    private let playerView = PlayerView()
    /// The thumbnail and the video over it. Both zoom together.
    private let screen = UIView()
    private lazy var zoom = ZoomView(screen)
    private let spinner = UIActivityIndicatorView(style: .large)
    private let controls = UIView()
    private let pill = UIView()
    private let playButton = UIButton(type: .system)
    private let muteButton = UIButton(type: .system)
    private let clock = UILabel()
    private let reel = FilmReelView()
    private var neighbors: [Thumbnails.Token] = []

    private var playback: Playback?
    private var wantsPlay = false
    private var didEnd = false
    private var resumesOnReturn = false
    /// The video was playing when the finger came down on the reel, and plays on when the reel has come to rest.
    private var resumesAfterSeek = false
    /// On its way off screen, though the user can still take that back.
    private var isLeaving = false
    /// Frames per second. The reel needs it to show single frames.
    private var rate = 30.0
    /// The newest place the reel asked for. One seek runs at a time and the next one goes here.
    private var target: (seconds: Double, exact: Bool)?
    private var isSeeking = false

    override var refusesDismiss: Bool { reel.isTouched || zoom.isZoomed }

    private var duration: Double {
        let known = playback?.item.duration.seconds ?? 0
        return known.isFinite && known > 0 ? known : max(item.duration, 0.1)
    }

    /// Where the video is, or will be as soon as the player gets there.
    private var position: Double {
        let now = playback?.player.currentTime().seconds ?? 0
        return target?.seconds ?? (now.isFinite ? now : 0)
    }

    private var isPlaying: Bool { playback.map { $0.player.timeControlStatus != .paused } ?? false }

    // MARK: Views

    override func viewDidLoad() {
        super.viewDidLoad()
        for item in [imageView, playerView] as [UIView] {
            item.frame = screen.bounds
            item.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            screen.addSubview(item)
        }
        playerView.isUserInteractionEnabled = false
        view.addSubview(zoom)
        tap.require(toFail: zoom.doubleTap)
        spinner.color = .white
        view.addSubview(spinner)
        setUpControls()
        addPill(above: FilmReelView.height + 64)
        // Starts right away, also on the page next to the one on screen.
        reel.pictures = ReelPictures(asset: asset, screenScale: view.traitCollection.displayScale)
        refresh()
        reel.prepare(width: view.bounds.width)
    }

    private func setUpControls() {
        pill.backgroundColor = UIColor(white: 0.12, alpha: 0.8)
        pill.layer.cornerRadius = 22
        clock.textColor = .white
        clock.textAlignment = .center
        clock.font = UIFontMetrics(forTextStyle: .subheadline)
            .scaledFont(for: .monospacedDigitSystemFont(ofSize: 14, weight: .medium), maximumPointSize: 24)
        clock.adjustsFontForContentSizeCategory = true
        for button in [playButton, muteButton] {
            button.tintColor = .white
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        }
        playButton.addTarget(self, action: #selector(togglePlay), for: .touchUpInside)
        muteButton.addTarget(self, action: #selector(toggleMute), for: .touchUpInside)
        reel.onPress = { [weak self] in self?.pressReel() }
        reel.onScrub = { [weak self] in self?.scrub(isDone: false) }
        reel.onRest = { [weak self] in self?.scrub(isDone: true) }
        reel.playing = { [weak self] in
            guard let self = self, self.isPlaying else { return nil }
            return self.position
        }

        let row = UIStackView(arrangedSubviews: [playButton, clock, muteButton])
        row.alignment = .center
        row.spacing = 4
        for item in [controls, pill, row, reel] as [UIView] { item.translatesAutoresizingMaskIntoConstraints = false }
        pill.addSubview(row)
        controls.addSubview(pill)
        controls.addSubview(reel)
        view.addSubview(controls)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: pill.topAnchor),
            row.bottomAnchor.constraint(equalTo: pill.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -4),
            pill.topAnchor.constraint(equalTo: controls.topAnchor),
            pill.centerXAnchor.constraint(equalTo: controls.centerXAnchor),
            reel.topAnchor.constraint(equalTo: pill.bottomAnchor, constant: 4),
            reel.leadingAnchor.constraint(equalTo: controls.leadingAnchor),
            reel.trailingAnchor.constraint(equalTo: controls.trailingAnchor),
            reel.bottomAnchor.constraint(equalTo: controls.bottomAnchor),
            reel.heightAnchor.constraint(equalToConstant: FilmReelView.height),
            // From edge to edge, also beside a notch.
            controls.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            controls.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -4),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        zoom.lay(out: fittedRect.size, in: view.bounds, side: CGFloat(max(asset.pixelWidth, asset.pixelHeight)))
        spinner.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
    }

    override func setChromeHidden(_ isHidden: Bool) { controls.alpha = isHidden ? 0 : 1 }

    // MARK: Life on screen

    override func settle() {
        reel.pictures?.comeToFront()
        if playback == nil, load == nil { startLoading() }
        showNeighbors()
    }

    override func showPoster(_ image: UIImage) {
        super.showPoster(image)
        reel.poster = image
    }

    /// The items on either side, past the ends of the reel.
    private func showNeighbors() {
        neighbors.forEach { $0.cancel() }
        neighbors = []
        for direction in [-1, 1] {
            var next = neighbor?(flat, direction)
            for distance in 1...FilmReelView.neighborCount {
                guard let found = next else { break }
                neighbors.append(loadThumbnail(found) { [weak self] event in
                    if case .image(let image) = event { self?.reel.setNeighbor(image, step: direction * distance) }
                })
                next = neighbor?(found, direction)
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isLeaving = false
        if resumesOnReturn { play() }
        resumesOnReturn = false
    }

    /// Also runs when a swipe to the next page starts, which the user can still take back.
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isLeaving = true
        resumesOnReturn = isPlaying || resumesAfterSeek
        pause()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isLeaving = false
        resumesOnReturn = false
        tearDown()
        zoom.zoomOut()
        stopLoading(isReady: false)
    }

    deinit {
        playback?.invalidate()
        neighbors.forEach { $0.cancel() }
    }

    override func startLoading() {
        tearDown()
        begin { load in
            let options = PHVideoRequestOptions()
            options.deliveryMode = .automatic
            options.isNetworkAccessAllowed = true
            options.progressHandler = progressHandler(for: load)
            return PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { [weak self] playerItem, info in
                let result = ResultInfo(info)
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.load === load, !result.isCancelled else { return }
                    guard let playerItem = playerItem else {
                        return self.report(.error(reason(for: result.error)), from: load)
                    }
                    self.start(playerItem)
                }
            }
        }
    }

    private func start(_ playerItem: AVPlayerItem) {
        let playback = Playback(playerItem, onChange: { [weak self] in self?.refresh() }, onEnd: { [weak self] in
            self?.didEnd = true
            self?.refresh()
        })
        self.playback = playback
        playerView.player = playback.player
        playback.player.isMuted = Self.isMuted
        reel.pictures?.use(playerItem.asset)
        readRate(of: playback)
        if let wanted = target {
            // The reel was moved before there was a video to move.
            seek(to: wanted.seconds, exact: true)
            playOnAfterSeek()
        } else if isLeaving {
            resumesOnReturn = true
        } else {
            play()
        }
    }

    private func readRate(of playback: Playback) {
        let asset = playback.item.asset
        Task { [weak self] in
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let rate = try? await track.load(.nominalFrameRate), rate > 0 else { return }
            guard let self = self, self.playback === playback else { return }
            self.rate = Double(rate)
            self.refresh()
        }
    }

    private func tearDown() {
        reel.stopRolling()
        wantsPlay = false
        didEnd = false
        isSeeking = false
        resumesAfterSeek = false
        target = nil
        guard let old = playback else { return }
        old.invalidate()
        playback = nil
        playerView.player = nil
        reel.pictures?.leave()
        refresh()
        // Lets music from another app come back.
        Self.audio.async { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    // MARK: Playing

    /// The audio session can block for a while, so it is set up off the main thread and only now,
    /// when there is something to hear.
    private func play() {
        guard let playback = playback else { return }
        resumesAfterSeek = false
        reel.stopRolling()
        wantsPlay = true
        Self.audio.async { [weak self] in
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.playback === playback, self.wantsPlay else { return }
                // The reel can also be left at the very end.
                if self.didEnd || self.reel.motion.frame == self.reel.motion.frames - 1 { self.seek(to: 0, exact: true) }
                self.didEnd = false
                playback.player.play()
            }
        }
    }

    private func pause() {
        wantsPlay = false
        resumesAfterSeek = false
        playback?.player.pause()
    }

    @objc private func togglePlay() {
        if playback == nil { return startLoading() }
        if isPlaying || resumesAfterSeek { pause() } else { play() }
    }

    @objc private func toggleMute() {
        Self.isMuted.toggle()
        playback?.player.isMuted = Self.isMuted
        refresh()
    }

    /// The video stops under the finger. One that is still loading was about to play.
    private func pressReel() {
        let resumes = resumesAfterSeek || (playback == nil ? load != nil : isPlaying)
        didEnd = false
        pause()
        resumesAfterSeek = resumes
        refresh()
    }

    /// The video does again what it did before the reel was touched. At its very end there is nothing left to play.
    private func playOnAfterSeek() {
        guard resumesAfterSeek, playback != nil, !reel.motion.isTouched, !reel.motion.isRolling else { return }
        if reel.motion.frame == reel.motion.frames - 1 { resumesAfterSeek = false } else { play() }
    }

    private func scrub(isDone: Bool) {
        let motion = reel.motion
        seek(to: motion.middle(of: motion.frame), exact: isDone || motion.isOpen)
        if isDone { playOnAfterSeek() }
        refresh()
    }

    private func seek(to seconds: Double, exact: Bool) {
        target = (seconds, exact)
        guard !isSeeking, let playback = playback else { return }
        isSeeking = true
        // Close to the right frame comes sooner than the right one, which is what a moving finger needs.
        let slack = exact ? CMTime.zero : CMTime(value: 1, timescale: 10)
        playback.player.seek(to: CMTime(seconds: seconds, preferredTimescale: 60_000),
                             toleranceBefore: slack, toleranceAfter: slack) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.playback === playback else { return }
                self.isSeeking = false
                if let next = self.target, next.seconds != seconds || next.exact != exact {
                    self.seek(to: next.seconds, exact: next.exact)
                } else if !exact {
                    // The finger has paused, so there is time for the right frame.
                    self.seek(to: seconds, exact: true)
                } else {
                    self.target = nil
                }
            }
        }
    }

    /// Reads everything from the player, so no copy of its state can go stale.
    private func refresh() {
        let player = playback?.player
        if let playback = playback {
            switch playback.item.status {
            case .failed:
                let message = reason(for: playback.item.error)
                tearDown()
                return fail(message)
            case .readyToPlay:
                if let load = load { report(.finished, from: load) }
            default:
                break
            }
        }
        if player?.timeControlStatus == .waitingToPlayAtSpecifiedRate { spinner.startAnimating() } else { spinner.stopAnimating() }
        let plays = isPlaying || resumesAfterSeek
        playButton.setImage(UIImage(systemName: plays ? "pause.fill" : "play.fill"), for: .normal)
        playButton.accessibilityLabel = plays ? "Pause" : "Play"
        muteButton.setImage(UIImage(systemName: Self.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"), for: .normal)
        muteButton.accessibilityLabel = Self.isMuted ? "Unmute" : "Mute"

        reel.setVideo(length: duration, rate: rate)
        reel.follow(position)
        let place = reel.motion.place, elapsed = Labels.length(Double(place.second)), total = Labels.length(duration)
        clock.text = reel.motion.isOpen ? "\(elapsed) · frame \(place.frame) of \(place.count)" : "\(elapsed) / \(total)"
        reel.accessibilityValue = "\(elapsed), frame \(place.frame) of \(place.count), of \(total)"
        reel.buffered = buffered(player)
    }

    /// Nil for a video that is on the device.
    private func buffered(_ player: AVPlayer?) -> ClosedRange<Double>? {
        guard let item = playback?.item, let now = player?.currentTime(),
              (item.asset as? AVURLAsset)?.url.isFileURL == false else { return nil }
        guard let ahead = item.loadedTimeRanges.map({ $0.timeRangeValue }).first(where: { $0.containsTime(now) }) else { return nil }
        let (start, end) = (ahead.start.seconds, ahead.end.seconds)
        return start.isFinite && end.isFinite && start <= end ? start...min(max(end, start), max(duration, start)) : nil
    }
}

/// A player and everything that watches it, so that one call removes all of it.
private final class Playback {
    let item: AVPlayerItem
    let player: AVPlayer
    private var watches: [NSKeyValueObservation] = []
    private var clock: Any?
    private var end: NSObjectProtocol?

    /// Both callbacks run on the main thread.
    init(_ item: AVPlayerItem, onChange: @escaping () -> Void, onEnd: @escaping () -> Void) {
        self.item = item
        player = AVPlayer(playerItem: item)
        let changed: () -> Void = { DispatchQueue.main.async(execute: onChange) }
        watches = [
            item.observe(\.status) { _, _ in changed() },
            item.observe(\.loadedTimeRanges) { _, _ in changed() },
            player.observe(\.timeControlStatus) { _, _ in changed() },
        ]
        clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: DispatchQueue.main) { _ in
            onChange()
        }
        end = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item,
                                                     queue: OperationQueue.main) { _ in onEnd() }
    }

    func invalidate() {
        player.pause()
        for watch in watches { watch.invalidate() }
        watches = []
        if let clock = clock { player.removeTimeObserver(clock) }
        clock = nil
        if let end = end { NotificationCenter.default.removeObserver(end) }
        end = nil
        player.replaceCurrentItem(with: nil)
    }
}

private final class PlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var player: AVPlayer? {
        get { (layer as? AVPlayerLayer)?.player }
        set { (layer as? AVPlayerLayer)?.player = newValue }
    }
}

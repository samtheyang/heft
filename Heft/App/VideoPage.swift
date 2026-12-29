import AVFoundation
import Photos
import UIKit

/// A video with its own controls. It has a player only while it is the page on screen.
final class VideoPage: MediaPage {
    private static let audio = DispatchQueue(label: "app.heft.audio", qos: .userInitiated)
    /// Muting one video mutes the next.
    private static var isMuted = false

    private let playerView = PlayerView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let controls = UIView()
    private let playButton = UIButton(type: .system)
    private let muteButton = UIButton(type: .system)
    private let elapsed = UILabel()
    private let total = UILabel()
    private let slider = UISlider()
    private let buffer = UIProgressView(progressViewStyle: .default)

    private var playback: Playback?
    private var wantsPlay = false
    private var didEnd = false
    private var resumesAfterSlide = false
    private var resumesOnReturn = false
    /// On its way off screen, though the user can still take that back.
    private var isLeaving = false
    /// The newest place the slider asked for. One seek runs at a time and the next one goes here.
    private var target: (seconds: Double, exact: Bool)?
    private var isSeeking = false

    override var refusesDismiss: Bool { slider.isTracking }

    private var duration: Double {
        let known = playback?.item.duration.seconds ?? 0
        return known.isFinite && known > 0 ? known : max(item.duration, 0.1)
    }

    private var isPlaying: Bool { playback.map { $0.player.timeControlStatus != .paused } ?? false }

    // MARK: Views

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(imageView)
        view.addSubview(playerView)
        playerView.isUserInteractionEnabled = false
        spinner.color = .white
        view.addSubview(spinner)
        setUpControls()
        addPill()
        refresh()
    }

    private func setUpControls() {
        controls.backgroundColor = UIColor(white: 0.12, alpha: 0.8)
        controls.layer.cornerRadius = 22
        for label in [elapsed, total] {
            label.textColor = .white
            label.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 12, weight: .medium))
            label.adjustsFontForContentSizeCategory = true
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        for button in [playButton, muteButton] {
            button.tintColor = .white
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        }
        playButton.addTarget(self, action: #selector(togglePlay), for: .touchUpInside)
        muteButton.addTarget(self, action: #selector(toggleMute), for: .touchUpInside)
        slider.minimumTrackTintColor = .white
        slider.maximumTrackTintColor = .clear
        slider.accessibilityLabel = "Position"
        slider.addTarget(self, action: #selector(slideBegan), for: .touchDown)
        slider.addTarget(self, action: #selector(slid), for: .valueChanged)
        slider.addTarget(self, action: #selector(slideEnded), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        buffer.trackTintColor = UIColor(white: 1, alpha: 0.2)
        buffer.progressTintColor = UIColor(white: 1, alpha: 0.4)
        buffer.isUserInteractionEnabled = false

        let track = UIView()
        let row = UIStackView(arrangedSubviews: [playButton, elapsed, track, total, muteButton])
        row.alignment = .center
        row.spacing = 8
        for item in [controls, row, buffer, slider] as [UIView] { item.translatesAutoresizingMaskIntoConstraints = false }
        track.addSubview(buffer)
        track.addSubview(slider)
        controls.addSubview(row)
        view.addSubview(controls)
        let safe = view.safeAreaLayoutGuide
        let fullWidth = controls.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -24)
        fullWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            slider.topAnchor.constraint(equalTo: track.topAnchor),
            slider.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            slider.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            slider.trailingAnchor.constraint(equalTo: track.trailingAnchor),
            buffer.leadingAnchor.constraint(equalTo: track.leadingAnchor, constant: 2),
            buffer.trailingAnchor.constraint(equalTo: track.trailingAnchor, constant: -2),
            buffer.centerYAnchor.constraint(equalTo: track.centerYAnchor),
            row.topAnchor.constraint(equalTo: controls.topAnchor),
            row.bottomAnchor.constraint(equalTo: controls.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: controls.leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(equalTo: controls.trailingAnchor, constant: -4),
            controls.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            controls.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),
            controls.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            fullWidth,
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        imageView.frame = fittedRect
        playerView.frame = fittedRect
        spinner.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
    }

    override func setChromeHidden(_ isHidden: Bool) { controls.alpha = isHidden ? 0 : 1 }

    // MARK: Life on screen

    override func settle() {
        if playback == nil, load == nil { startLoading() }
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
        resumesOnReturn = isPlaying
        pause()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isLeaving = false
        resumesOnReturn = false
        tearDown()
        stopLoading(isReady: false)
    }

    deinit { playback?.invalidate() }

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
        if isLeaving { resumesOnReturn = true } else { play() }
    }

    private func tearDown() {
        wantsPlay = false
        didEnd = false
        isSeeking = false
        target = nil
        guard let old = playback else { return }
        old.invalidate()
        playback = nil
        playerView.player = nil
        refresh()
        // Lets music from another app come back.
        Self.audio.async { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    // MARK: Playing

    /// The audio session can block for a while, so it is set up off the main thread and only now,
    /// when there is something to hear.
    private func play() {
        guard let playback = playback else { return }
        wantsPlay = true
        Self.audio.async { [weak self] in
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.playback === playback, self.wantsPlay else { return }
                if self.didEnd { self.seek(to: 0, exact: true) }
                self.didEnd = false
                playback.player.play()
            }
        }
    }

    private func pause() {
        wantsPlay = false
        playback?.player.pause()
    }

    @objc private func togglePlay() {
        if playback == nil { return startLoading() }
        if isPlaying { pause() } else { play() }
    }

    @objc private func toggleMute() {
        Self.isMuted.toggle()
        playback?.player.isMuted = Self.isMuted
        refresh()
    }

    @objc private func slideBegan() {
        resumesAfterSlide = isPlaying
        pause()
    }

    @objc private func slid() {
        didEnd = false
        seek(to: Double(slider.value) * duration, exact: false)
        refresh()
    }

    @objc private func slideEnded() {
        seek(to: Double(slider.value) * duration, exact: true)
        if resumesAfterSlide { play() }
    }

    private func seek(to seconds: Double, exact: Bool) {
        target = (seconds, exact)
        guard !isSeeking, let playback = playback else { return }
        isSeeking = true
        let slack = exact ? CMTime.zero : CMTime(value: 1, timescale: 4)
        playback.player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                             toleranceBefore: slack, toleranceAfter: slack) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.playback === playback else { return }
                self.isSeeking = false
                if let next = self.target, next.seconds != seconds || next.exact != exact {
                    self.seek(to: next.seconds, exact: next.exact)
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
        let looksPlaying = isPlaying || (slider.isTracking && resumesAfterSlide)
        playButton.setImage(UIImage(systemName: looksPlaying ? "pause.fill" : "play.fill"), for: .normal)
        playButton.accessibilityLabel = looksPlaying ? "Pause" : "Play"
        muteButton.setImage(UIImage(systemName: Self.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"), for: .normal)
        muteButton.accessibilityLabel = Self.isMuted ? "Unmute" : "Mute"

        let now = player?.currentTime() ?? .zero
        let seconds = target?.seconds ?? (now.seconds.isFinite ? now.seconds : 0)
        elapsed.text = Labels.length(seconds)
        total.text = Labels.length(duration)
        if !slider.isTracking { slider.value = Float(seconds / duration) }
        slider.accessibilityValue = "\(Labels.length(seconds)) of \(Labels.length(duration))"
        let ranges: [CMTimeRange] = playback?.item.loadedTimeRanges.map { $0.timeRangeValue } ?? []
        let ahead = ranges.first { $0.containsTime(now) }
        buffer.progress = ahead.map { Float(min(1, $0.end.seconds / duration)) } ?? 0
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

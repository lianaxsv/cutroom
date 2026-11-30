import AVFoundation
import Observation
import SwiftUI

/// Plays a list of clips. The edit is a composition, so cuts and speed changes play back seamlessly.
@MainActor
@Observable
final class PlayerModel {
    @ObservationIgnored let player = AVPlayer()
    var isPlaying = false
    var time: Double = 0
    var duration: Double = 0
    var isReady = false
    /// Set while a cut is being auditioned from the source.
    var isPreviewing = false
    var error: String?

    /// Called after each playhead update.
    @ObservationIgnored var onTick: (() -> Void)?
    @ObservationIgnored private(set) var clips: [Clip] = []
    @ObservationIgnored private var media: LoadedMedia?
    @ObservationIgnored private var observer: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var boundary: Any?
    @ObservationIgnored private var editItem: AVPlayerItem?
    @ObservationIgnored private var resumeTime: Double = 0
    @ObservationIgnored private var previewGeneration = UUID()
    /// Every live player, held weakly, so starting one can pause the rest. Entries vanish when a player is released.
    @ObservationIgnored private static let all = NSHashTable<PlayerModel>.weakObjects()

    init() {
        player.actionAtItemEnd = .pause
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, !self.isPreviewing else { return }
                self.time = max(0, time.seconds.isFinite ? time.seconds : 0)
                self.onTick?()
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
                if self.isPreviewing { self.endPreview() } else { self.isPlaying = false; self.time = self.duration }
            }
        }
        PlayerModel.all.add(self)
    }

    deinit {
        if let observer { player.removeTimeObserver(observer) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    func detach() {
        pause()
        PlayerModel.all.remove(self)
    }

    /// The moment of the source currently on screen.
    var sourceTime: Double {
        EditEngine.sourceTime(forEdit: time, in: clips)?.time ?? 0
    }

    /// Loads a new edit. Keeps the playhead on the same moment of the source when that moment still exists.
    func load(_ media: LoadedMedia, clips newClips: [Clip], keepPosition: Bool = true) {
        let wasPlaying = isPlaying
        let anchor = keepPosition && isReady ? sourceTime : nil
        if isPreviewing { endPreview(restore: false) }
        self.media = media
        do {
            let composition = try Composer.compose(media, clips: newClips)
            let item = AVPlayerItem(asset: composition)
            item.audioTimePitchAlgorithm = .timeDomain
            clips = newClips
            duration = EditEngine.duration(of: newClips)
            editItem = item
            player.replaceCurrentItem(with: item)
            error = nil
            isReady = true
            var target = 0.0
            if let anchor { target = min(EditEngine.nextEditTime(fromSource: anchor, in: newClips), max(0, duration - 0.05)) }
            time = target
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            if wasPlaying { play() } else { isPlaying = false }
        } catch {
            player.replaceCurrentItem(with: nil)
            editItem = nil
            clips = []
            duration = 0
            isPlaying = false
            isReady = false
            self.error = error.localizedDescription
        }
    }

    func play() {
        guard isReady else { return }
        for other in PlayerModel.all.allObjects where other !== self { other.pause() }
        if isPreviewing { endPreview() }
        if time >= duration - 0.08 { seek(to: 0) }
        player.play()
        isPlaying = true
    }

    func pause() {
        if isPreviewing { endPreview() }
        player.pause()
        isPlaying = false
    }

    func toggle() { isPlaying ? pause() : play() }

    func seek(to editTime: Double) {
        if isPreviewing { endPreview() }
        guard isReady else { return }
        let target = min(max(0, editTime), max(0, duration - 0.02))
        time = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        onTick?()
    }

    /// Jumps to a moment of the source, or the next surviving moment if it is cut.
    func seek(toSource sourceTime: Double) {
        seek(to: EditEngine.nextEditTime(fromSource: sourceTime, in: clips))
    }

    /// Plays a stretch of the untouched source, so a suggested cut can be heard before deciding.
    func preview(source range: ClosedRange<Double>) {
        guard let media else { return }
        for other in PlayerModel.all.allObjects where other !== self { other.pause() }
        if isPreviewing { endPreview(restore: false) } else { resumeTime = time }
        player.pause()
        let item = AVPlayerItem(asset: media.asset)
        item.forwardPlaybackEndTime = CMTime(seconds: min(range.upperBound, media.duration), preferredTimescale: 600)
        let generation = UUID()
        previewGeneration = generation
        isPreviewing = true
        isPlaying = true
        player.replaceCurrentItem(with: item)
        player.seek(to: CMTime(seconds: max(0, range.lowerBound), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in if self?.isPreviewing == true, self?.previewGeneration == generation { self?.player.play() } }
        }
    }

    private func endPreview(restore: Bool = true) {
        guard isPreviewing else { return }
        previewGeneration = UUID()
        isPreviewing = false
        isPlaying = false
        player.pause()
        if restore {
            player.replaceCurrentItem(with: editItem)
            guard editItem != nil else { time = 0; return }
            player.seek(to: CMTime(seconds: resumeTime, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            time = resumeTime
        }
    }
}

/// Shows an AVPlayer without the system controls.
struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    var gravity: AVLayerVideoGravity = .resizeAspect

    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = gravity
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: PlayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        view.playerLayer.videoGravity = gravity
    }

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

enum AudioSession {
    /// Lets the video be heard with the ring switch on silent.
    static func activate() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
    }
}


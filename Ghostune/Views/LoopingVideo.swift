import AVFoundation
import SwiftUI

/// Muted, full-bleed video (like Spotify Canvas), kept in sync with the music:
/// it follows the audio position (looping when the video is shorter), pause, seek and speed.
///
/// Light on the CPU: gapless loop with `AVPlayerLooper`, small drifts corrected by nudging the rate
/// (seeks only for big jumps), capped at 30 fps, and fully paused while the window is hidden.
struct LoopingVideo: NSViewRepresentable {
    let url: URL
    /// Live music position, whether it plays, and its speed (the video follows the speed too).
    let clock: () -> (time: Double, playing: Bool, rate: Float)

    static let maxFPS: Int32 = 30

    final class PlayerView: NSView {
        let playerLayer = AVPlayerLayer()
        let player = AVQueuePlayer()
        var clock: (() -> (time: Double, playing: Bool, rate: Float))?
        private var url: URL?
        private var looper: AVPlayerLooper?
        private var loadTask: Task<Void, Never>?
        private var duration: Double = 0
        private var timer: Timer?
        private var seeking = false
        private var visible = true
        private var occlusionObserver: NSObjectProtocol?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.backgroundColor = NSColor.black.cgColor
            player.isMuted = true
            player.automaticallyWaitsToMinimizeStalling = false
            player.preventsDisplaySleepDuringVideoPlayback = false
            playerLayer.player = player
            playerLayer.videoGravity = .resizeAspectFill
            playerLayer.frame = bounds
            playerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            layer?.addSublayer(playerLayer)
        }

        required init?(coder: NSCoder) { fatalError() }

        deinit {
            if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
            timer?.invalidate()
            loadTask?.cancel()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
            occlusionObserver = nil
            guard let window else { stop(); return }
            // No video decoding while the window is hidden, minimized or covered (the music keeps going).
            occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let w = self.window else { return }
                    self.visible = w.occlusionState.contains(.visible)
                    if self.visible { self.start() } else { self.stop() }
                }
            }
            visible = window.occlusionState.contains(.visible)
            start()
        }

        func load(_ url: URL) {
            guard url != self.url else { return }
            self.url = url
            loadTask?.cancel()
            looper?.disableLooping()
            looper = nil
            player.removeAllItems()
            duration = 0
            loadTask = Task { [weak self] in
                let asset = AVURLAsset(url: url)
                let item = AVPlayerItem(asset: asset)
                item.preferredForwardBufferDuration = 2
                if let track = try? await asset.loadTracks(withMediaType: .video).first,
                   let fps = try? await track.load(.nominalFrameRate), fps > Float(LoopingVideo.maxFPS) + 1,
                   let comp = try? await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset) {
                    comp.frameDuration = CMTime(value: 1, timescale: LoopingVideo.maxFPS)
                    item.videoComposition = comp
                }
                let dur = (try? await asset.load(.duration))?.seconds ?? 0
                guard let self, !Task.isCancelled, self.url == url, dur.isFinite else { return }
                self.duration = dur
                self.looper = AVPlayerLooper(player: self.player, templateItem: item)
                self.start()
            }
        }

        func start() {
            timer?.invalidate()
            timer = nil
            guard visible, window != nil, duration > 0 else { return }
            let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sync() }
            }
            t.tolerance = 0.1
            RunLoop.main.add(t, forMode: .common)
            timer = t
            sync()
        }

        func stop() {
            timer?.invalidate()
            timer = nil
            player.pause()
        }

        private func sync() {
            guard visible, let clock, duration > 0.5, let item = player.currentItem, item.status == .readyToPlay else { return }
            let (time, playing, speed) = clock()
            let target = time.truncatingRemainder(dividingBy: duration)
            let cur = player.currentTime().seconds
            guard cur.isFinite, !seeking else { return }
            // Signed drift (positive = video ahead), taking the loop point into account.
            var drift = cur - target
            if drift > duration / 2 { drift -= duration } else if drift < -duration / 2 { drift += duration }

            if playing {
                if abs(drift) > 0.6 {
                    // Big jump (seek, track change, repeat): seek once, a bit ahead to absorb the seek time.
                    seek(to: (target + 0.1 * Double(speed)).truncatingRemainder(dividingBy: duration), exact: false)
                    player.rate = speed
                } else if abs(drift) > 0.04 {
                    // Small drift: catch up smoothly by playing slightly faster / slower.
                    let correction = Float(max(-0.15, min(0.15, drift * 0.5)))
                    player.rate = speed * (1 - correction)
                } else if player.rate != speed {
                    player.rate = speed
                }
            } else {
                if player.rate != 0 { player.pause() }
                if abs(drift) > 0.08 { seek(to: target, exact: true) }
            }
        }

        private func seek(to t: Double, exact: Bool) {
            seeking = true
            let tol = exact ? CMTime.zero : CMTime(seconds: 0.05, preferredTimescale: 600)
            player.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600), toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
                Task { @MainActor in self?.seeking = false }
            }
        }
    }

    func makeNSView(context: Context) -> PlayerView {
        let v = PlayerView()
        v.clock = clock
        v.load(url)
        return v
    }

    func updateNSView(_ v: PlayerView, context: Context) {
        v.clock = clock
        v.load(url)
    }

    static func dismantleNSView(_ v: PlayerView, coordinator: ()) {
        v.stop()
    }
}

import AVFoundation
import MediaPlayer
import AppKit

enum RepeatMode: Int { case off, all, one }

/// Offline player built on AVAudioEngine (so the equalizer can process the sound),
/// with queue, shuffle, repeat, sleep timer, background audio and lock-screen controls.
///
/// Graph: two "decks" (player node → deck mixer → per-track gain) for crossfades → mixer → speed/pitch → equalizer → output.
@MainActor
@Observable
final class AudioPlayer {
    let equalizer = Equalizer()

    private let engine = AVAudioEngine()
    private let bus = AVAudioMixerNode()
    private let timePitch = AVAudioUnitTimePitch()

    /// One playback lane. Two of them let the next track fade in while the current one fades out.
    private final class Deck {
        let node = AVAudioPlayerNode()
        /// Takes the file in its own format and converts it to the fixed graph format. Reconnecting a player
        /// to a mixer input is allowed while the engine runs, unlike reconfiguring an effect unit
        /// (doing that during a crossfade raised an NSException in AVAudioEngine and crashed the app).
        let mix = AVAudioMixerNode()
        /// Per-track gain (volume normalization). EQ unit used only for its global gain (-96…+24 dB).
        let gain = AVAudioUnitEQ(numberOfBands: 1)
        /// Format of the player → deck mixer connection (the current file's).
        var format: AVAudioFormat?
        init() { gain.bands[0].bypass = true }
    }
    private let decks = [Deck(), Deck()]
    private var active = 0
    private var deck: Deck { decks[active] }
    /// The deck fading out during a crossfade.
    private var fadingDeck: Deck?

    private var file: AVAudioFile?
    private var token = 0
    private var seekOffset: Double = 0
    private var ticker: Timer?
    private var fadeTimer: Timer?
    private var rampTimer: Timer?

    private var original: [PlayableTrack] = []
    private(set) var queue: [PlayableTrack] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var shuffle = false
    private(set) var repeatMode: RepeatMode = .off

    /// The list the queue was started from (playlist, collection…): shuffle and repeat
    /// are remembered per list, like Spotify.
    private(set) var contextKey: String?
    private static let modesKey = "player.modesByContext"

    /// True while the app is in the background: the UI isn't refreshed then (saves battery / heat).
    private var inBackground = false

    // MARK: Settings

    /// Playback speed (0.5…2). With `pitchFollowsSpeed`, it sounds like TikTok "slowed" / "sped up" edits.
    private(set) var rate: Float = UserDefaults.standard.object(forKey: "player.rate") as? Float ?? 1
    /// true = pitch changes with speed (slowed / sped up effect), false = same pitch.
    private(set) var pitchFollowsSpeed: Bool = UserDefaults.standard.object(forKey: "player.pitchFollows") as? Bool ?? true
    /// Crossfade length in seconds (0 = off).
    var crossfade: Double = UserDefaults.standard.object(forKey: "player.crossfade") as? Double ?? 3 {
        didSet { UserDefaults.standard.set(crossfade, forKey: "player.crossfade"); scheduleFade() }
    }
    /// Brings every track to a similar loudness.
    var normalizeVolume: Bool = UserDefaults.standard.object(forKey: "player.normalize") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(normalizeVolume, forKey: "player.normalize")
            if let id = current?.id { deck.gain.globalGain = gainDB(for: id) }
        }
    }

    /// Output volume (0…1), independent of the system volume, like Music.
    var volume: Float = UserDefaults.standard.object(forKey: "player.volume") as? Float ?? 1 {
        didSet {
            // No reassignment here: writing `volume` from its own didSet recursed until the stack overflowed.
            // Callers keep it within 0…1 (the slider's range, the mute button).
            let v = min(max(volume, 0), 1)
            engine.mainMixerNode.outputVolume = v
            UserDefaults.standard.set(v, forKey: "player.volume")
        }
    }

    /// Sleep timer: stop at a date, or at the end of the current track.
    private(set) var sleepAt: Date?
    private(set) var sleepAtTrackEnd = false

    /// Called when a track starts playing (used for history / play counts).
    var onTrackStarted: ((String) -> Void)?

    var current: PlayableTrack? { queue.indices.contains(index) ? queue[index] : nil }
    var upcoming: ArraySlice<PlayableTrack> { queue.indices.contains(index) ? queue[(index + 1)...] : [] }

    init() {
        engine.attach(bus)
        engine.attach(timePitch)
        engine.attach(equalizer.unit)
        let std = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)
        for (i, d) in decks.enumerated() {
            engine.attach(d.node)
            engine.attach(d.mix)
            engine.attach(d.gain)
            // Fixed for the app's lifetime: never reconfigured while running.
            engine.connect(d.mix, to: d.gain, format: std)
            engine.connect(d.gain, to: bus, fromBus: 0, toBus: i, format: std)
            connect(d, format: std)
        }
        engine.connect(bus, to: timePitch, format: std)
        engine.connect(timePitch, to: equalizer.unit, format: std)
        engine.connect(equalizer.unit, to: engine.mainMixerNode, format: nil)
        applyRate()
        engine.mainMixerNode.outputVolume = volume
        engine.prepare()

        setupRemoteCommands()
        observeSession()
    }

    /// Points the deck's player at its mixer in the file's format (safe while the engine runs).
    private func connect(_ d: Deck, format: AVAudioFormat?) {
        engine.disconnectNodeOutput(d.node)
        engine.connect(d.node, to: d.mix, format: format)
        d.format = format
    }

    // MARK: - Queue

    /// - Parameters:
    ///   - shuffled: forces shuffle on/off; `nil` reuses what was chosen last time for this list.
    ///   - context: identifies the list being played, to remember its shuffle / repeat modes.
    ///   - startAt: the track the user picked (always played first, even with shuffle on); `nil` = start of the list.
    func play(_ tracks: [PlayableTrack], startAt: Int? = nil, shuffled: Bool? = nil, context: String? = nil) {
        guard !tracks.isEmpty else { return }
        original = tracks
        contextKey = context
        let saved = context.flatMap(Self.savedModes)
        let shuffled = shuffled ?? saved?.shuffle ?? false
        shuffle = shuffled
        if context != nil { repeatMode = saved?.repeat ?? .off }
        saveModes()
        if shuffled {
            var rest = tracks
            let first: PlayableTrack? = startAt.flatMap { rest.indices.contains($0) ? rest.remove(at: $0) : nil }
            rest.shuffle()
            queue = (first.map { [$0] } ?? []) + rest
            index = 0
        } else {
            queue = tracks
            index = min(startAt ?? 0, tracks.count - 1)
        }
        load(at: 0, play: true)
    }

    /// Drops the other copies of `track` from the queue, keeping the one playing and `index` on it.
    /// (Reading `current` inside `removeAll` on `queue` was an exclusive-access violation: it crashed.)
    private func removeOtherCopies(of track: PlayableTrack) {
        let currentID = current?.id
        queue.removeAll { $0.id == track.id && $0.id != currentID }
        if let currentID, let i = queue.firstIndex(where: { $0.id == currentID }) { index = i }
    }

    func playNext(_ track: PlayableTrack) {
        guard current != nil else { play([track]); return }
        removeOtherCopies(of: track)
        queue.insert(track, at: min(index + 1, queue.count))
        if !original.contains(track) { original.append(track) }
        saveState()
    }

    func addToQueue(_ track: PlayableTrack) {
        guard current != nil else { play([track]); return }
        removeOtherCopies(of: track)
        queue.append(track)
        if !original.contains(track) { original.append(track) }
        saveState()
        scheduleFade()
    }

    /// Moves items within the "up next" list (offsets relative to `upcoming`).
    func moveUpcoming(from source: IndexSet, to destination: Int) {
        var up = Array(upcoming)
        up.move(fromOffsets: source, toOffset: destination)
        queue = Array(queue[...index]) + up
        saveState()
    }

    func removeUpcoming(at offsets: IndexSet) {
        var up = Array(upcoming)
        up.remove(atOffsets: offsets)
        queue = Array(queue[...index]) + up
        saveState()
        scheduleFade()
    }

    func jump(toUpcoming offset: Int) {
        let target = index + 1 + offset
        guard queue.indices.contains(target) else { return }
        index = target
        load(at: 0, play: true)
    }

    func toggleShuffle() {
        defer { saveModes(); saveState() }
        guard let cur = current else { shuffle.toggle(); return }
        shuffle.toggle()
        if shuffle {
            var rest = original.filter { $0.id != cur.id }
            rest.shuffle()
            queue = [cur] + rest
            index = 0
        } else {
            queue = original
            index = original.firstIndex(of: cur) ?? 0
        }
    }

    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
        saveModes()
        saveState()
        scheduleFade()
    }

    // MARK: - Remembered modes (per list)

    private static func savedModes(for key: String) -> (shuffle: Bool, repeat: RepeatMode)? {
        guard let all = UserDefaults.standard.dictionary(forKey: modesKey),
              let m = all[key] as? [String: Int] else { return nil }
        return (m["shuffle"] == 1, RepeatMode(rawValue: m["repeat"] ?? 0) ?? .off)
    }

    private func saveModes() {
        guard let key = contextKey else { return }
        var all = UserDefaults.standard.dictionary(forKey: Self.modesKey) ?? [:]
        all[key] = ["shuffle": shuffle ? 1 : 0, "repeat": repeatMode.rawValue]
        UserDefaults.standard.set(all, forKey: Self.modesKey)
    }

    /// Removes tracks whose files were deleted.
    func forget(ids: Set<String>) {
        guard let cur = current else { return }
        original.removeAll { ids.contains($0.id) }
        queue.removeAll { ids.contains($0.id) }
        if ids.contains(cur.id) {
            stopOutput()
            index = 0
            if queue.isEmpty { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
            else { load(at: 0, play: false) }
        } else {
            index = queue.firstIndex(of: cur) ?? 0
        }
        saveState()
    }

    // MARK: - Transport

    func togglePlay() { isPlaying ? pause() : resume() }

    func resume() {
        guard current != nil else { return }
        if file == nil { load(at: currentTime, play: true); return }
        startEngine()
        deck.node.play()
        isPlaying = true
        startTicker()
        scheduleFade()
        updateNowPlaying()
    }

    func pause() {
        finishFade()
        currentTime = playbackPosition
        deck.node.pause()
        engine.pause()
        isPlaying = false
        stopTicker()
        cancelFadeTimer()
        updateNowPlaying()
        saveState()
    }

    func next() {
        guard let target = nextIndex() else { pause(); seek(to: 0); return }
        index = target
        load(at: 0, play: true)
    }

    private func nextIndex() -> Int? {
        guard !queue.isEmpty else { return nil }
        if index + 1 < queue.count { return index + 1 }
        return repeatMode != .off ? 0 : nil
    }

    func previous() {
        if playbackPosition > 3 { seek(to: 0); return }
        previousTrack()
    }

    /// Always goes back to the previous track (swipe right), never just restarts.
    func previousTrack() {
        if index > 0 { index -= 1 } else if repeatMode == .all { index = queue.count - 1 } else { seek(to: 0); return }
        load(at: 0, play: true)
    }

    func seek(to seconds: Double) {
        load(at: max(0, min(seconds, duration)), play: isPlaying, countsAsStart: false)
    }

    func skip(by seconds: Double) { seek(to: playbackPosition + seconds) }

    // MARK: - Speed

    func setRate(_ r: Float) {
        rate = min(max(r, 0.5), 2)
        UserDefaults.standard.set(rate, forKey: "player.rate")
        applyRate()
        scheduleFade()
        updateNowPlaying()
    }

    func setPitchFollowsSpeed(_ on: Bool) {
        pitchFollowsSpeed = on
        UserDefaults.standard.set(on, forKey: "player.pitchFollows")
        applyRate()
    }

    private func applyRate() {
        timePitch.rate = rate
        // Varispeed-like: pitch moves with speed (1200 cents per octave).
        timePitch.pitch = pitchFollowsSpeed ? 1200 * log2(rate) : 0
        timePitch.bypass = rate == 1
    }

    // MARK: - Sleep timer

    func setSleepTimer(minutes: Int?) {
        sleepAtTrackEnd = false
        sleepAt = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
        scheduleFade()
    }

    func setSleepAtTrackEnd() {
        sleepAt = nil
        sleepAtTrackEnd = true
        scheduleFade()
    }

    var sleepRemaining: TimeInterval? { sleepAt.map { max(0, $0.timeIntervalSinceNow) } }

    // MARK: - Engine

    /// Precise current position (not rounded to the UI refresh), used to sync the video background.
    var livePosition: Double { playbackPosition }

    private var playbackPosition: Double {
        guard isPlaying, let last = deck.node.lastRenderTime, let t = deck.node.playerTime(forNodeTime: last) else { return currentTime }
        // sampleTime is slightly negative for a moment after play(): never report (or save) a negative position.
        return min(max(seekOffset + Double(t.sampleTime) / t.sampleRate, 0), duration)
    }

    private func startEngine() {
        if !engine.isRunning { try? engine.start() }
    }

    private func stopOutput() {
        token += 1
        finishFade()
        cancelFadeTimer()
        deck.node.stop()
        engine.pause()
        file = nil
        isPlaying = false
        stopTicker()
    }

    /// - Parameter fadeIn: starts silent on the idle deck (crossfade); the caller ramps the volumes.
    private func load(at seconds: Double, play: Bool, countsAsStart: Bool = true, fadeIn: Bool = false) {
        guard let track = current else { return }
        token += 1
        let myToken = token
        cancelFadeTimer()
        if !fadeIn { finishFade() }
        let d = deck
        d.node.stop()

        guard let f = try? AVAudioFile(forReading: track.fileURL) else {
            // Unreadable file: skip it.
            if index + 1 < queue.count { index += 1; load(at: 0, play: play) } else { stopOutput() }
            return
        }
        file = f
        let format = f.processingFormat
        if d.format != format { connect(d, format: format) }
        d.gain.globalGain = gainDB(for: track.id)
        d.node.volume = fadeIn ? 0 : 1

        let sr = format.sampleRate
        duration = Double(f.length) / sr
        let start = AVAudioFramePosition(min(max(seconds, 0), duration) * sr)
        let remaining = AVAudioFrameCount(max(f.length - start, 0))
        seekOffset = Double(start) / sr
        currentTime = seekOffset

        if remaining > 0 {
            d.node.scheduleSegment(f, startingFrame: start, frameCount: remaining, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.token == myToken else { return }
                    self.trackEnded()
                }
            }
        }

        if play {
            startEngine()
            d.node.play()
            isPlaying = true
            startTicker()
            if countsAsStart { onTrackStarted?(track.id) }
            scheduleFade()
        } else {
            isPlaying = false
        }
        updateNowPlaying()
        saveState()
        // Measure the loudness of this track and the next one ahead of time.
        analyzeLoudness(track)
        if let n = nextIndex(), queue.indices.contains(n) { analyzeLoudness(queue[n]) }
    }

    private func trackEnded() {
        if sleepAtTrackEnd { sleepAtTrackEnd = false; pause(); seek(to: 0); return }
        if repeatMode == .one { load(at: 0, play: true); return }
        next()
    }

    // MARK: - Crossfade

    /// Plans the start of the crossfade `crossfade` seconds before the end of the current track.
    private func scheduleFade() {
        cancelFadeTimer()
        guard isPlaying, crossfade > 0, fadingDeck == nil, repeatMode != .one, !sleepAtTrackEnd,
              duration > crossfade * 3, nextIndex() != nil else { return }
        let remaining = (duration - playbackPosition) / Double(rate)
        let delay = remaining - crossfade
        guard delay > 0.05 else { return }
        let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.startCrossfade() }
        }
        t.tolerance = 0.02
        RunLoop.main.add(t, forMode: .common)
        fadeTimer = t
    }

    private func cancelFadeTimer() {
        fadeTimer?.invalidate()
        fadeTimer = nil
    }

    private func startCrossfade() {
        guard isPlaying, let target = nextIndex() else { return }
        let outgoing = deck
        fadingDeck = outgoing
        active = 1 - active
        index = target
        load(at: 0, play: true, fadeIn: true)

        let inIdx = active, outIdx = 1 - active
        let length = crossfade
        let start = Date()
        rampTimer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let p = min(Date().timeIntervalSince(start) / length, 1)
                // Equal-power curves: the overall loudness stays steady during the fade.
                self.decks[outIdx].node.volume = Float(cos(p * .pi / 2))
                self.decks[inIdx].node.volume = Float(sin(p * .pi / 2))
                if p >= 1 {
                    self.finishFade()
                    self.scheduleFade()   // plan the fade into the track after this one
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        rampTimer = t
    }

    /// Ends a crossfade right away (pause, skip, seek…): silences the old track, full volume on the new one.
    private func finishFade() {
        rampTimer?.invalidate()
        rampTimer = nil
        if let old = fadingDeck {
            old.node.stop()
            old.node.volume = 1
            fadingDeck = nil
        }
        deck.node.volume = 1
    }

    // MARK: - Volume normalization

    private static let loudnessKey = "player.loudness"
    private var loudness: [String: Float] = (UserDefaults.standard.dictionary(forKey: loudnessKey) as? [String: Float]) ?? [:]
    private var analyzing: Set<String> = []

    /// Gain (dB) bringing this track to the target loudness, 0 if unknown or disabled.
    private func gainDB(for id: String) -> Float {
        guard normalizeVolume else { return 0 }
        return loudness[id] ?? 0
    }

    /// Reads the file once (in the background) to measure its loudness; cached forever.
    private func analyzeLoudness(_ track: PlayableTrack) {
        guard loudness[track.id] == nil, !analyzing.contains(track.id) else { return }
        analyzing.insert(track.id)
        let url = track.fileURL, id = track.id
        Task.detached(priority: .utility) {
            let gain = Self.measureGain(url)
            await MainActor.run {
                self.analyzing.remove(id)
                guard let gain else { return }
                self.loudness[id] = gain
                UserDefaults.standard.set(self.loudness, forKey: Self.loudnessKey)
                // Applies right away if this track is playing (usually within the first second).
                if self.current?.id == id { self.deck.gain.globalGain = self.gainDB(for: id) }
            }
        }
    }

    /// RMS-based gain to reach about -14 dBFS, limited to ±9 dB and so peaks don't clip.
    nonisolated private static func measureGain(_ url: URL) -> Float? {
        guard let f = try? AVAudioFile(forReading: url),
              let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 65536) else { return nil }
        var sum: Double = 0, count: Double = 0, peak: Float = 0
        let channels = Int(f.processingFormat.channelCount)
        while f.framePosition < f.length {
            guard (try? f.read(into: buf)) != nil, buf.frameLength > 0, let data = buf.floatChannelData else { break }
            let n = Int(buf.frameLength)
            for c in 0..<channels {
                let ch = data[c]
                for i in stride(from: 0, to: n, by: 2) {   // every other sample is plenty
                    let v = ch[i]
                    sum += Double(v * v)
                    peak = max(peak, abs(v))
                }
            }
            count += Double((n + 1) / 2 * channels)
        }
        guard count > 0, sum > 0 else { return nil }
        let rmsDB = Float(10 * log10(sum / count))
        let peakDB = 20 * log10(max(peak, 1e-6))
        var gain = -14 - rmsDB
        gain = min(gain, -1 - peakDB)   // keep 1 dB of headroom
        return min(max(gain, -9), 9)
    }

    // MARK: - Ticker

    private func startTicker() {
        guard ticker == nil else { return }
        // In the background nobody sees the progress bar: only check the sleep timer, once a second.
        let interval = inBackground ? 1.0 : 0.25
        var ticks = 0
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.inBackground { self.currentTime = self.playbackPosition }
                if let s = self.sleepAt, s <= .now { self.sleepAt = nil; self.pause() }
                // Saves the position now and then, to resume there if the app gets killed.
                ticks += 1
                if Double(ticks) * interval >= 10 { ticks = 0; self.savePosition() }
            }
        }
        t.tolerance = interval * 0.2
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    // MARK: - Resume after relaunch

    private static let stateKey = "player.state"
    private static let positionKey = "player.state.position"

    /// Saves the queue and where we are, to pick up there next time the app starts.
    private func saveState() {
        guard current != nil else { UserDefaults.standard.removeObject(forKey: Self.stateKey); return }
        let state: [String: Any] = [
            "queue": queue.map(\.id),
            "original": original.map(\.id),
            "current": current?.id ?? "",
            "context": contextKey ?? "",
            "shuffle": shuffle,
            "repeat": repeatMode.rawValue,
        ]
        UserDefaults.standard.set(state, forKey: Self.stateKey)
        savePosition()
    }

    private func savePosition() {
        UserDefaults.standard.set(playbackPosition, forKey: Self.positionKey)
    }

    /// Restores the last queue (paused, at the saved position). `resolve` turns an id into a playable track.
    func restoreState(resolve: (String) -> PlayableTrack?) {
        guard current == nil, let s = UserDefaults.standard.dictionary(forKey: Self.stateKey),
              let ids = s["queue"] as? [String], let cur = s["current"] as? String else { return }
        let q = ids.compactMap(resolve)
        guard let i = q.firstIndex(where: { $0.id == cur }) else { return }
        queue = q
        original = ((s["original"] as? [String]) ?? ids).compactMap(resolve)
        index = i
        let ctx = s["context"] as? String ?? ""
        contextKey = ctx.isEmpty ? nil : ctx
        shuffle = s["shuffle"] as? Bool ?? false
        repeatMode = RepeatMode(rawValue: s["repeat"] as? Int ?? 0) ?? .off
        load(at: UserDefaults.standard.double(forKey: Self.positionKey), play: false, countsAsStart: false)
    }

    // MARK: - System events

    private func observeSession() {
        let nc = NotificationCenter.default
        // A hidden / minimized window doesn't need a progress bar refreshed 4 times a second.
        nc.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let hidden = !NSApp.occlusionState.contains(.visible)
                guard hidden != self.inBackground else { return }
                self.inBackground = hidden
                if !hidden { self.currentTime = self.playbackPosition }
                if self.ticker != nil { self.stopTicker(); self.startTicker() }
            }
        }
        nc.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.savePosition() }
        }
        nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.current != nil else { return }
                let pos = self.playbackPosition
                let wasPlaying = self.isPlaying
                self.finishFade()
                for d in self.decks { d.format = nil }
                self.load(at: pos, play: wasPlaying, countsAsStart: false)
            }
        }
    }

    // MARK: - Media keys / Control Center (Now Playing)

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        for cmd in [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand, c.nextTrackCommand,
                    c.previousTrackCommand, c.changePlaybackPositionCommand] { cmd.isEnabled = true }
        for cmd in [c.skipForwardCommand, c.skipBackwardCommand, c.seekForwardCommand, c.seekBackwardCommand] { cmd.isEnabled = false }
        c.playCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.resume() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.togglePlay() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.previous() }; return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated { self?.seek(to: e.positionTime) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let track = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(rate),
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: index,
            MPNowPlayingInfoPropertyPlaybackQueueCount: queue.count,
        ]
        if let url = track.artworkURL, let image = ImageCache.image(url) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        // On macOS the media keys go to the app whose playback state says it is playing.
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }
}

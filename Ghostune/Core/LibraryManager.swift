import AVFoundation
import Foundation
import SwiftData
import AppKit

/// Adds collections, syncs them and downloads their sounds one by one.
@MainActor
@Observable
final class LibraryManager {
    private let context: ModelContext
    private var queue: [String] = []
    /// Sounds already downloaded that are fetched again: they stay playable meanwhile,
    /// and keep their current file if the new download fails.
    private var refreshing: Set<String> = []
    private var worker: Task<Void, Never>?

    private(set) var isDownloading = false
    private(set) var currentTitle: String?
    private(set) var doneInRun = 0
    private(set) var totalInRun = 0
    var lastError: String?

    init(context: ModelContext) {
        self.context = context
        Storage.ensureDirectories()
        YTDLP.warmUp()
        // Anything interrupted last time goes back to the queue.
        for track in allTracks() where track.status == .downloading || track.status == .pending {
            track.status = .pending
            enqueue(track.videoID)
        }
    }

    // MARK: - Collections

    /// Adds (or re-syncs) a collection from a TikTok link. Returns the collection.
    @discardableResult
    func addCollection(link raw: String) async throws -> TTCollection {
        let link = try await Self.resolve(raw)
        let listing = try await YTDLP.list(url: link)
        guard !listing.entries.isEmpty else {
            throw YTDLP.Failure(message: "Spooky n'a trouvé aucune vidéo 👻 Vérifie que la collection est bien publique.")
        }

        let collection = findCollection(link) ?? {
            let parsed = Self.parseCollection(link)
            let c = TTCollection(sourceURL: link, title: parsed?.title ?? listing.title, owner: parsed?.owner ?? listing.uploader)
            context.insert(c)
            return c
        }()

        // One fetch for the whole listing instead of one query per sound (keeps the UI fluid on big collections).
        var known = tracksByID(listing.entries.map(\.id))
        var ids: [String] = []
        let hidden = Set(collection.hiddenIDs)
        for entry in listing.entries where !hidden.contains(entry.id) {
            ids.append(entry.id)
            if let existing = known[entry.id] {
                existing.sourceURL = entry.url
            } else {
                let t = Track(videoID: entry.id, sourceURL: entry.url, title: entry.title, uploader: entry.uploader)
                context.insert(t)
                known[entry.id] = t
            }
        }
        if collection.customOrder {
            // Keep the user's order; new sounds go on top, removed ones disappear.
            let fresh = Set(ids)
            let kept = collection.trackIDs.filter { fresh.contains($0) }
            let keptSet = Set(kept)
            collection.trackIDs = ids.filter { !keptSet.contains($0) } + kept
        } else {
            collection.trackIDs = ids
        }
        collection.lastSync = .now
        try? context.save()

        for id in collection.trackIDs {
            if let t = known[id], t.status != .done { t.status = .pending; enqueue(id) }
        }
        return collection
    }

    func sync(_ collection: TTCollection) async {
        do {
            try await addCollection(link: collection.sourceURL)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func delete(_ collection: TTCollection) {
        let ids = Set(collection.trackIDs)
        context.delete(collection)
        let stillUsed = Set(allCollections().flatMap(\.trackIDs))
            .union(allPlaylists().flatMap(\.trackIDs))
            .union(allTracks().filter(\.isFavorite).map(\.videoID))
        for id in ids.subtracting(stillUsed) {
            if let t = findTrack(id) { deleteFiles(t); context.delete(t) }
        }
        queue.removeAll { ids.contains($0) && !stillUsed.contains($0) }
        try? context.save()
    }

    // MARK: - Videos (Canvas-like background)

    /// "video" or "artwork" — what the full-screen player shows behind the controls.
    static let backgroundKey = "player.background"
    var videoBackgroundEnabled: Bool { UserDefaults.standard.string(forKey: Self.backgroundKey) == "video" }

    private var videoQueue: [String] = []
    private var videoWorker: Task<Void, Never>?
    private(set) var videosPending = 0

    /// Queues the video of every downloaded sound that doesn't have one yet.
    func fetchMissingVideos() {
        guard videoBackgroundEnabled else { return }
        for t in allTracks() where t.status == .done && t.videoFileName == nil {
            enqueueVideo(t.videoID)
        }
        if !videoQueue.isEmpty { startVideoWorker() }
    }

    /// Plays this one first (the track currently shown in the player).
    func prioritizeVideo(for id: String) {
        guard videoBackgroundEnabled, let t = findTrack(id), t.status == .done, t.videoFileName == nil else { return }
        videoQueue.removeAll { $0 == id }
        videoQueue.insert(id, at: 0)
        startVideoWorker()
    }

    private func enqueueVideo(_ id: String) {
        guard !videoQueue.contains(id) else { return }
        videoQueue.append(id)
        startVideoWorker()
    }

    private func startVideoWorker() {
        videosPending = videoQueue.count
        guard videoWorker == nil else { return }
        videoWorker = Task { [weak self] in
            guard let self else { return }
            while !self.videoQueue.isEmpty {
                // Sounds first: yt-dlp runs one job at a time, so a video would delay the next sound.
                if self.isDownloading {
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                let id = self.videoQueue.removeFirst()
                self.videosPending = self.videoQueue.count
                guard self.videoBackgroundEnabled, let t = self.findTrack(id), t.videoFileName == nil else { continue }
                let tmp = Storage.temp.appendingPathComponent("v-\(id)", isDirectory: true)
                if let r = try? await YTDLP.downloadVideo(url: t.sourceURL, into: tmp) {
                    let src = URL(fileURLWithPath: r.path)
                    let name = "\(id).\(src.pathExtension.isEmpty ? "mp4" : src.pathExtension)"
                    let dest = Storage.videos.appendingPathComponent(name)
                    try? FileManager.default.removeItem(at: dest)
                    if (try? FileManager.default.moveItem(at: src, to: dest)) != nil {
                        t.videoFileName = name
                        try? self.context.save()
                    }
                }
                try? FileManager.default.removeItem(at: tmp)
            }
            self.videosPending = self.videoQueue.count
            self.videoWorker = nil
        }
    }

    /// Frees space: removes every downloaded video.
    func deleteAllVideos() {
        videoQueue.removeAll()
        for t in allTracks() { t.videoFileName = nil }
        try? context.save()
        try? FileManager.default.removeItem(at: Storage.videos)
        Storage.ensureDirectories()
    }

    // MARK: - Auto sync

    var autoSyncEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "autoSync") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoSync") }
    }
    private(set) var isAutoSyncing = false

    /// Re-syncs every collection not synced in the last 30 minutes (silently).
    func autoSync() async {
        guard autoSyncEnabled, !isAutoSyncing else { return }
        isAutoSyncing = true
        defer { isAutoSyncing = false }
        let stale = allCollections().filter { ($0.lastSync ?? .distantPast) < Date().addingTimeInterval(-30 * 60) }
        for c in stale {
            _ = try? await addCollection(link: c.sourceURL)
        }
    }

    /// Pull-to-refresh: syncs every collection now and returns how many new sounds were found.
    @discardableResult
    func refreshAll() async -> Int {
        // An automatic sync may already be running: wait for it, then sync everything.
        while isAutoSyncing { try? await Task.sleep(for: .milliseconds(200)) }
        let before = Set(allTracks().map(\.videoID))
        await syncAll()
        return allTracks().filter { !before.contains($0.videoID) }.count
    }

    /// Syncs every collection now (ignores the 30-minute delay).
    func syncAll() async {
        guard !isAutoSyncing else { return }
        isAutoSyncing = true
        defer { isAutoSyncing = false }
        for c in allCollections() {
            do { try await addCollection(link: c.sourceURL) } catch { lastError = error.localizedDescription }
        }
    }

    // MARK: - Tracks

    func toggleFavorite(_ track: Track) {
        track.isFavorite.toggle()
        track.favoritedAt = track.isFavorite ? .now : nil
        try? context.save()
    }

    func recordPlay(_ id: String) {
        guard let t = findTrack(id) else { return }
        t.playCount += 1
        t.lastPlayedAt = .now
        try? context.save()
    }

    func rename(_ track: Track, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        track.customTitle = n.isEmpty ? nil : n
        try? context.save()
    }

    /// Deletes the sound everywhere (file, collections, playlists).
    func deleteTrack(_ track: Track) {
        let id = track.videoID
        for c in allCollections() { c.trackIDs.removeAll { $0 == id } }
        for p in allPlaylists() { p.trackIDs.removeAll { $0 == id } }
        queue.removeAll { $0 == id }
        deleteFiles(track)
        context.delete(track)
        try? context.save()
    }

    // MARK: - Editing (title, cover, order) — like Spotify

    func applyEdits(to collection: TTCollection, title: String, cover: CoverChange, orderedIDs: [String]) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { collection.title = t }
        collection.coverFileName = apply(cover, old: collection.coverFileName)
        let removed = Set(collection.trackIDs).subtracting(orderedIDs)
        if !removed.isEmpty { collection.hiddenIDs = Array(Set(collection.hiddenIDs).union(removed)) }
        if orderedIDs != collection.trackIDs.filter({ !removed.contains($0) }) { collection.customOrder = true }
        collection.trackIDs = orderedIDs
        try? context.save()
    }

    func applyEdits(to playlist: Playlist, title: String, cover: CoverChange, orderedIDs: [String]) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { playlist.name = t }
        playlist.coverFileName = apply(cover, old: playlist.coverFileName)
        playlist.trackIDs = orderedIDs
        playlist.updatedAt = .now
        try? context.save()
    }

    /// Puts a removed sound back in a collection (undo of "hidden").
    func restoreHidden(in collection: TTCollection) async {
        collection.hiddenIDs = []
        try? context.save()
        await sync(collection)
    }

    private func apply(_ change: CoverChange, old: String?) -> String? {
        switch change {
        case .keep:
            return old
        case .remove:
            if let old { try? FileManager.default.removeItem(at: Storage.artwork.appendingPathComponent(old)) }
            return nil
        case .set(let image):
            if let old { try? FileManager.default.removeItem(at: Storage.artwork.appendingPathComponent(old)) }
            let name = "cover-\(UUID().uuidString).jpg"
            let side: CGFloat = 900
            if let cg = image.cg, let square = ImageTools.squareCropped(cg, side: Int(side)) {
                try? ImageTools.jpeg(square, quality: 0.88)?.write(to: Storage.artwork.appendingPathComponent(name))
            }
            return name
        }
    }

    // MARK: - Playlists

    @discardableResult
    func createPlaylist(named name: String, with ids: [String] = []) -> Playlist {
        let p = Playlist(name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Ma playlist" : name)
        p.trackIDs = ids
        context.insert(p)
        try? context.save()
        return p
    }

    func add(_ track: Track, to playlist: Playlist) {
        guard !playlist.trackIDs.contains(track.videoID) else { return }
        playlist.trackIDs.append(track.videoID)
        playlist.updatedAt = .now
        try? context.save()
    }

    func remove(ids: [String], from playlist: Playlist) {
        playlist.trackIDs.removeAll { ids.contains($0) }
        playlist.updatedAt = .now
        try? context.save()
    }

    func move(in playlist: Playlist, from: IndexSet, to: Int) {
        playlist.trackIDs.move(fromOffsets: from, toOffset: to)
        playlist.updatedAt = .now
        try? context.save()
    }

    func rename(_ playlist: Playlist, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { playlist.name = n; try? context.save() }
    }

    func delete(_ playlist: Playlist) {
        context.delete(playlist)
        try? context.save()
    }

    func tracks(in collection: TTCollection) -> [Track] {
        let ids = collection.trackIDs
        let found = (try? context.fetch(FetchDescriptor<Track>(predicate: #Predicate { ids.contains($0.videoID) }))) ?? []
        let byID = Dictionary(found.map { ($0.videoID, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { byID[$0] }
    }

    func retry(_ track: Track) {
        track.status = .pending
        track.errorMessage = nil
        enqueue(track.videoID)
    }

    func retryAllFailed() {
        for t in allTracks() where t.status == .failed { retry(t) }
    }

    /// Downloads a sound again (e.g. to get the original sound mixed with the music).
    func redownload(_ track: Track) {
        guard track.status == .done else { return retry(track) }
        refreshing.insert(track.videoID)
        enqueue(track.videoID)
    }

    /// Downloads again every sound fetched before the switch to the video's own soundtrack.
    func redownloadOldAudio() {
        for t in allTracks() where t.hasOldAudio { redownload(t) }
    }

    func deleteEverything() {
        queue.removeAll()
        for c in allCollections() { context.delete(c) }
        for p in allPlaylists() { context.delete(p) }
        for t in allTracks() { context.delete(t) }
        try? context.save()
        try? FileManager.default.removeItem(at: Storage.media)
        try? FileManager.default.removeItem(at: Storage.artwork)
        try? FileManager.default.removeItem(at: Storage.videos)
        Storage.ensureDirectories()
    }

    // MARK: - Download queue

    private func enqueue(_ id: String) {
        guard !queue.contains(id) else { return }
        queue.append(id)
        totalInRun += 1
        startWorkerIfNeeded()
    }

    private func startWorkerIfNeeded() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            await self?.runQueue()
        }
    }

    private func runQueue() async {
        isDownloading = true
        // Keeps App Nap from slowing the downloads down while the window is hidden.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Téléchargement des sons")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        while !queue.isEmpty {
            let id = queue.removeFirst()
            guard let track = findTrack(id), track.status != .done || refreshing.contains(id) else { continue }
            await download(track)
            doneInRun += 1
        }

        isDownloading = false
        currentTitle = nil
        doneInRun = 0
        totalInRun = 0
        worker = nil
    }

    /// yt-dlp now fetches the video (its soundtrack is the real mix: music + original sound).
    /// Keeps only the audio track, copied as-is into an .m4a (no re-encoding, no quality loss).
    /// Falls back to the original file if the export fails.
    nonisolated private static func extractAudio(from src: URL) async -> URL {
        guard ["mp4", "mov", "m4v"].contains(src.pathExtension.lowercased()) else { return src }
        let asset = AVURLAsset(url: src)
        // A composition holding only the audio track, so the .m4a carries no video.
        let audioOnly = AVMutableComposition()
        guard let audio = try? await asset.loadTracks(withMediaType: .audio).first,
              let range = try? await audio.load(.timeRange),
              let dst = audioOnly.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
              (try? dst.insertTimeRange(range, of: audio, at: .zero)) != nil
        else { return src }
        let out = src.deletingPathExtension().appendingPathExtension("m4a")
        // Passthrough keeps TikTok's AAC untouched; re-encode only if passthrough is refused.
        for preset in [AVAssetExportPresetPassthrough, AVAssetExportPresetAppleM4A] {
            guard let export = AVAssetExportSession(asset: audioOnly, presetName: preset) else { continue }
            try? FileManager.default.removeItem(at: out)
            do {
                try await export.export(to: out, as: .m4a)
                try? FileManager.default.removeItem(at: src)
                return out
            } catch {
                print("[audio] export \(preset) failed: \(error)")
            }
        }
        try? FileManager.default.removeItem(at: out)
        return src
    }

    private func download(_ track: Track) async {
        let isRefresh = refreshing.remove(track.videoID) != nil
        if !isRefresh { track.status = .downloading }
        currentTitle = track.displayTitle
        let tmp = Storage.temp.appendingPathComponent(track.videoID, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        do {
            let result = try await YTDLP.download(url: track.sourceURL, into: tmp)
            let src = await Self.extractAudio(from: URL(fileURLWithPath: result.path))
            let ext = src.pathExtension.isEmpty ? "mp3" : src.pathExtension
            let name = "\(track.videoID).\(ext)"
            let dest = Storage.media.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: src, to: dest)

            if let old = track.fileName, old != name {
                try? FileManager.default.removeItem(at: Storage.media.appendingPathComponent(old))
            }
            track.fileName = name
            track.audioVersion = Track.currentAudioVersion
            track.title = Self.niceTitle(result.title, description: result.description.isEmpty ? track.title : result.description)
            if !result.artist.isEmpty { track.artist = result.artist }
            if !result.uploader.isEmpty { track.uploader = result.uploader }
            track.duration = result.duration
            if let art = await Self.fetchArtwork(result.thumbnail, id: track.videoID) {
                track.artworkFileName = art
            }
            track.status = .done
            track.errorMessage = nil
            if videoBackgroundEnabled { enqueueVideo(track.videoID) }
        } catch where isRefresh {
            // Keep the sound we already have.
            print("[download] re-download of \(track.videoID) failed: \(error)")
        } catch {
            track.status = .failed
            track.errorMessage = error.localizedDescription
        }
        try? context.save()
    }

    // MARK: - Helpers

    private func deleteFiles(_ t: Track) {
        if let f = t.fileURL { try? FileManager.default.removeItem(at: f) }
        if let a = t.artworkURL { try? FileManager.default.removeItem(at: a) }
        if let v = t.videoURL { try? FileManager.default.removeItem(at: v) }
    }

    func findTrack(_ id: String) -> Track? {
        try? context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.videoID == id })).first
    }

    /// The tracks with these ids, fetched in one query.
    private func tracksByID(_ ids: [String]) -> [String: Track] {
        let found = (try? context.fetch(FetchDescriptor<Track>(predicate: #Predicate { ids.contains($0.videoID) }))) ?? []
        return Dictionary(found.map { ($0.videoID, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func findCollection(_ url: String) -> TTCollection? {
        try? context.fetch(FetchDescriptor<TTCollection>(predicate: #Predicate { $0.sourceURL == url })).first
    }

    private func allTracks() -> [Track] { (try? context.fetch(FetchDescriptor<Track>())) ?? [] }
    private func allCollections() -> [TTCollection] { (try? context.fetch(FetchDescriptor<TTCollection>())) ?? [] }
    private func allPlaylists() -> [Playlist] { (try? context.fetch(FetchDescriptor<Playlist>())) ?? [] }

    /// "original sound" titles are useless: fall back to the video caption.
    private static func niceTitle(_ track: String, description: String) -> String {
        let lower = track.lowercased()
        let originalWords = ["original", "orijinal", "оригинал", "оригінал", "izvorni", "oryginal", "原声", "原聲",
                             "オリジナル", "오리지널", "suara asli", "âm thanh gốc", "เสียงต้นฉบับ", "الصوت الأصلي", "originalton", "eredeti hang"]
        if lower.isEmpty || originalWords.contains(where: { lower.contains($0) }) {
            let d = description.trimmingCharacters(in: .whitespacesAndNewlines)
            if !d.isEmpty { return String(d.prefix(80)) }
        }
        return track
    }

    private static func fetchArtwork(_ url: String, id: String) async -> String? {
        guard let u = URL(string: url), !url.isEmpty,
              let (data, resp) = try? await URLSession.shared.data(from: u),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let thumb = ImageTools.thumbnail(data: data, maxPixel: 600),
              let jpeg = ImageTools.jpeg(thumb, quality: 0.85)
        else { return nil }
        let name = "\(id).jpg"
        let dest = Storage.artwork.appendingPathComponent(name)
        try? jpeg.write(to: dest)
        ImageCache.invalidate(dest)
        return name
    }

    /// Extracts the first URL from pasted text and follows short links (vm./vt.tiktok.com).
    static func resolve(_ raw: String) async throws -> String {
        let detector = try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              var url = match.url, url.host()?.contains("tiktok.com") == true
        else { throw YTDLP.Failure(message: "Colle un lien TikTok valide.") }

        if url.host() != "www.tiktok.com" {
            var req = URLRequest(url: url)
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
            if let (_, resp) = try? await URLSession.shared.data(for: req), let final = resp.url { url = final }
        }
        // Drop tracking parameters.
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        comps?.query = nil
        comps?.fragment = nil
        if comps?.host == "m.tiktok.com" || comps?.host == "tiktok.com" { comps?.host = "www.tiktok.com" }
        return comps?.string ?? url.absoluteString
    }

    /// `/@owner/collection/My-Title-123` → ("My Title", "owner")
    static func parseCollection(_ link: String) -> (title: String, owner: String)? {
        guard let url = URL(string: link) else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 3, parts[1] == "collection" else { return nil }
        let owner = String(parts[0].dropFirst())
        var slug = parts[2]
        if let dash = slug.lastIndex(of: "-") { slug = String(slug[..<dash]) }
        let title = (slug.removingPercentEncoding ?? slug).replacingOccurrences(of: "-", with: " ")
        return (title, owner)
    }
}

enum CoverChange {
    case keep, remove
    case set(NSImage)
}

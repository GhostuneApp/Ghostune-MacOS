import Foundation
import SwiftData

enum TrackStatus: String, Codable {
    case pending, downloading, done, failed
}

@Model
final class Track {
    @Attribute(.unique) var videoID: String
    var sourceURL: String
    var title: String
    var artist: String
    var uploader: String
    var duration: Double
    var fileName: String?
    var artworkFileName: String?
    var statusRaw: String
    var errorMessage: String?
    var addedAt: Date
    // Music-app features
    var customTitle: String?
    var isFavorite: Bool = false
    var favoritedAt: Date?
    var lastPlayedAt: Date?
    var playCount: Int = 0
    var videoFileName: String?
    /// How the sound was fetched: 0 = TikTok's bare music track (old downloads),
    /// 1 = the video's own soundtrack but low quality (32 kb/s), 2 = the video's own soundtrack
    /// at the best quality TikTok offers.
    var audioVersion: Int = 0

    static let currentAudioVersion = 2
    var hasOldAudio: Bool { status == .done && audioVersion < Self.currentAudioVersion }

    init(videoID: String, sourceURL: String, title: String, uploader: String) {
        self.videoID = videoID
        self.sourceURL = sourceURL
        self.title = title
        self.artist = uploader
        self.uploader = uploader
        self.duration = 0
        self.statusRaw = TrackStatus.pending.rawValue
        self.addedAt = .now
    }

    var status: TrackStatus {
        get { TrackStatus(rawValue: statusRaw) ?? .pending }
        set { statusRaw = newValue.rawValue }
    }

    var fileURL: URL? { fileName.map { Storage.media.appendingPathComponent($0) } }
    var artworkURL: URL? { artworkFileName.map { Storage.artwork.appendingPathComponent($0) } }
    var videoURL: URL? { videoFileName.map { Storage.videos.appendingPathComponent($0) } }

    var displayTitle: String {
        if let c = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty { return c }
        let t = TitleCleaner.clean(title)
        return t.isEmpty ? "Son TikTok" : t
    }

    var playable: PlayableTrack? {
        guard status == .done, let fileURL else { return nil }
        return PlayableTrack(id: videoID, title: displayTitle, artist: artist, fileURL: fileURL, artworkURL: artworkURL, duration: duration)
    }
}

@Model
final class TTCollection {
    @Attribute(.unique) var sourceURL: String
    var title: String
    var owner: String
    /// Ordered list of `Track.videoID`s, as in TikTok.
    var trackIDs: [String]
    var createdAt: Date
    var lastSync: Date?
    /// Custom cover picked by the user (in Storage.artwork).
    var coverFileName: String?
    /// True once the user reordered the list: syncs then keep this order.
    var customOrder: Bool = false
    /// Sounds the user removed from this collection (not re-added on sync).
    var hiddenIDs: [String] = []

    var coverURL: URL? { coverFileName.map { Storage.artwork.appendingPathComponent($0) } }

    init(sourceURL: String, title: String, owner: String) {
        self.sourceURL = sourceURL
        self.title = title
        self.owner = owner
        self.trackIDs = []
        self.createdAt = .now
    }
}

/// A playlist made by the user inside the app.
@Model
final class Playlist {
    var name: String
    var trackIDs: [String]
    var createdAt: Date
    var updatedAt: Date
    var coverFileName: String?

    var coverURL: URL? { coverFileName.map { Storage.artwork.appendingPathComponent($0) } }

    init(name: String) {
        self.name = name
        self.trackIDs = []
        self.createdAt = .now
        self.updatedAt = .now
    }
}

/// Sendable snapshot used by the player.
struct PlayableTrack: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let artist: String
    let fileURL: URL
    let artworkURL: URL?
    let duration: Double
}

enum TrackSort: String, CaseIterable, Identifiable {
    case original, recent, title, artist, mostPlayed
    var id: String { rawValue }
    var label: String {
        switch self {
        case .original: "Ordre d'origine"
        case .recent: "Ajouts récents"
        case .title: "Titre (A-Z)"
        case .artist: "Artiste (A-Z)"
        case .mostPlayed: "Les plus écoutés"
        }
    }

    func apply(_ tracks: [Track]) -> [Track] {
        switch self {
        case .original: tracks
        case .recent: tracks.sorted { $0.addedAt > $1.addedAt }
        case .title: tracks.sorted { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
        case .artist: tracks.sorted { $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending }
        case .mostPlayed: tracks.sorted { $0.playCount > $1.playCount }
        }
    }
}

/// Turns TikTok captions into readable song titles: removes #hashtags.
enum TitleCleaner {
    private static let tag = try! NSRegularExpression(pattern: #"#[\p{L}\p{N}_.\p{M}]+"#)
    private static let filler: Set<String> = ["fyp", "foryou", "foryoupage", "fypシ", "fypage", "viral", "trending", "pourtoi",
                                              "fy", "xyzbca", "edit", "edits", "tiktok", "parati", "explore", "capcut"]

    /// Titles are read constantly (rows, sorting, search, the player): run the regex once per caption.
    /// NSCache is thread-safe, so this works from any thread.
    nonisolated(unsafe) private static let cache = NSCache<NSString, NSString>()

    static func clean(_ raw: String) -> String {
        if let hit = cache.object(forKey: raw as NSString) { return hit as String }
        let out = compute(raw)
        cache.setObject(out as NSString, forKey: raw as NSString)
        return out
    }

    private static func compute(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.contains("#") else { return s }
        let range = NSRange(s.startIndex..., in: s)
        var out = tag.stringByReplacingMatches(in: s, range: range, withTemplate: "")
        out = out.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: " |-–—·•:,.!/…").union(.whitespacesAndNewlines))
        if !out.isEmpty { return out }

        // Caption was only hashtags: keep the meaningful tags as words.
        let words = tag.matches(in: s, range: range).compactMap { Range($0.range, in: s).map { String(s[$0].dropFirst()) } }
        let useful = words.filter { !filler.contains($0.lowercased()) && !$0.lowercased().hasPrefix("fyp") }
        return (useful.isEmpty ? words : useful).prefix(3).joined(separator: " ")
    }
}

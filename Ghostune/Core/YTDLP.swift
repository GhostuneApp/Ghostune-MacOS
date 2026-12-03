import Foundation

/// Swift façade over the embedded yt-dlp (Python) — every call runs on one serial queue.
enum YTDLP {
    private static let queue = DispatchQueue(label: "tiktokplayer.python", qos: .userInitiated)
    nonisolated(unsafe) private static var startError: String?
    nonisolated(unsafe) private static var started = false

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    struct Entry: Decodable, Sendable {
        let id: String
        let url: String
        let title: String
        let uploader: String
    }

    struct Listing: Decodable, Sendable {
        let id: String
        let title: String
        let uploader: String
        let entries: [Entry]
    }

    struct Download: Decodable, Sendable {
        let id: String
        let path: String
        let title: String
        let artist: String
        let uploader: String
        let description: String
        let duration: Double
        let thumbnail: String
    }

    struct Video: Decodable, Sendable {
        let id: String
        let path: String
    }

    struct Version: Decodable, Sendable {
        let version: String
        let path: String
    }

    /// Location of an updated yt-dlp (zipapp) downloaded from GitHub, if any.
    static var updatedYTDLPURL: URL {
        Storage.root.appendingPathComponent("yt-dlp.zip")
    }

    private static func ensureStarted() throws {
        if !started {
            let extra = FileManager.default.fileExists(atPath: updatedYTDLPURL.path) ? updatedYTDLPURL.path : nil
            startError = PythonBridge.start(withExtraPath: extra)
            started = true
        }
        if let startError { throw Failure(message: startError) }
    }

    private static func call<T: Decodable>(_ function: String, _ args: [String: Any]) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                do {
                    try ensureStarted()
                    let data = try JSONSerialization.data(withJSONObject: args)
                    let raw = PythonBridge.call(function, json: String(decoding: data, as: UTF8.self))
                    let rawData = Data(raw.utf8)
                    let status = try JSONDecoder().decode(Status.self, from: rawData)
                    guard status.ok else {
                        if let trace = status.trace { print("[yt-dlp] \(trace)") }
                        throw Failure(message: cleanError(status.error ?? "Erreur inconnue"))
                    }
                    cont.resume(returning: try JSONDecoder().decode(T.self, from: rawData))
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private struct Status: Decodable {
        let ok: Bool
        let error: String?
        let trace: String?
    }

    private static func cleanError(_ s: String) -> String {
        var s = s.replacingOccurrences(of: "ERROR: ", with: "")
        if let r = s.range(of: #"^\[[^\]]+\] [^:]+: "#, options: .regularExpression) { s.removeSubrange(r) }
        return s
    }

    /// Starts Python and imports yt-dlp in the background, so the first sync / download doesn't pay for it.
    static func warmUp() {
        Task.detached(priority: .utility) { _ = try? await version() }
    }

    static func version() async throws -> Version {
        try await call("version", [:])
    }

    static func list(url: String, cookies: URL? = nil) async throws -> Listing {
        var args: [String: Any] = ["url": url]
        if let cookies { args["cookies"] = cookies.path }
        return try await call("list_collection", args)
    }

    static func download(url: String, into dir: URL, cookies: URL? = nil) async throws -> Download {
        var args: [String: Any] = ["url": url, "dir": dir.path]
        if let cookies { args["cookies"] = cookies.path }
        return try await call("download", args)
    }

    static func downloadVideo(url: String, into dir: URL) async throws -> Video {
        try await call("download_video", ["url": url, "dir": dir.path])
    }

    /// Downloads the latest yt-dlp release (a zip importable by Python). Takes effect on next launch.
    static func downloadLatestRelease() async throws {
        let src = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp")!
        let (tmp, response) = try await URLSession.shared.download(from: src)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure(message: "Téléchargement de yt-dlp impossible")
        }
        let fm = FileManager.default
        try? fm.removeItem(at: updatedYTDLPURL)
        try fm.moveItem(at: tmp, to: updatedYTDLPURL)
    }

    static func removeUpdatedRelease() {
        try? FileManager.default.removeItem(at: updatedYTDLPURL)
    }
}

enum Storage {
    /// Paths are computed once (they're read for every track on every render: no disk access there).
    static let root: URL = {
        // `-storage.root <path>` at launch uses another folder (testing a first launch without touching the library).
        let custom = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["storage.root"] as? String
        let url = custom.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Ghostune", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static let mediaURL = root.appendingPathComponent("Media", isDirectory: true)
    private static let artworkURL = root.appendingPathComponent("Artwork", isDirectory: true)
    private static let videosURL = root.appendingPathComponent("Videos", isDirectory: true)
    private static let tempURL = root.appendingPathComponent("Temp", isDirectory: true)

    /// Plain paths, for building file URLs (hot path: no disk access).
    static var media: URL { mediaURL }
    static var artwork: URL { artworkURL }
    static var videos: URL { videosURL }
    static var temp: URL { tempURL }

    /// Recreates the folders (at launch, and after "delete everything" / "delete videos" removed them).
    static func ensureDirectories() {
        for url in [mediaURL, artworkURL, videosURL, tempURL] {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    static func bytes(in dir: URL) -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    static func usedBytes() -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0
        for base in [media, artwork, videos] {
            let files = (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            for f in files {
                total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return total
    }
}

import AppKit
import Foundation
import Observation
import Security

/// Looks for a newer Ghostune on GitHub, downloads its DMG and installs it over the running app.
///
/// The app is Developer ID signed and not sandboxed, so it can do the whole job itself:
/// download → check the signature (same team as the running app, accepted by Gatekeeper) →
/// copy next to the current app → quit → swap the two → reopen.
@MainActor
@Observable
final class Updater {
    struct Release: Equatable {
        let version: String
        let notes: String
        let dmgURL: URL
        let size: Int64
        let pageURL: URL
    }

    enum Phase: Equatable {
        case idle
        case checking
        case downloading(Double)
        case installing
        case failed(String)
    }

    /// A newer version waiting to be installed.
    private(set) var available: Release?
    private(set) var phase: Phase = .idle
    /// The launch popup (once per new version, or when asked from the menu).
    var showPopup = false
    /// The top banner can be closed for the rest of this session.
    var bannerClosed = false
    /// Answer to a check the person asked for ("Tu as la dernière version").
    var manualMessage: String?

    private static let releaseURL = URL(string: "https://api.github.com/repos/GhostuneApp/Ghostune-MacOS/releases/latest")!
    private static let seenKey = "update.popupSeenVersion"
    private var lastCheck: Date?

    var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    var bannerVisible: Bool { available != nil && !bannerClosed }
    var isBusy: Bool {
        switch phase {
        case .checking, .downloading, .installing: true
        default: false
        }
    }

    // MARK: - Looking for a version

    /// Checks at launch, then every few hours (a Mac stays open for days).
    func runChecks() async {
        while !Task.isCancelled {
            await check()
            try? await Task.sleep(for: .seconds(6 * 3600))
        }
    }

    /// `manual`: asked from the menu or the settings: ignores the pause between checks and answers either way.
    func check(manual: Bool = false) async {
        guard !isBusy else { return }
        if !manual, let lastCheck, Date().timeIntervalSince(lastCheck) < 30 * 60 { return }
        lastCheck = Date()
        phase = .checking
        defer { if phase == .checking { phase = .idle } }

        guard let release = await Self.fetchLatest() else {
            if manual { manualMessage = "Impossible de contacter GitHub pour l'instant. Réessaie dans un moment." }
            return
        }
        guard release.version.compare(currentVersion, options: .numeric) == .orderedDescending else {
            available = nil
            if manual { manualMessage = "Tu as déjà la dernière version (\(currentVersion))." }
            return
        }
        available = release
        bannerClosed = false
        // The popup shows once per version; the banner stays until the update is installed.
        if manual || UserDefaults.standard.string(forKey: Self.seenKey) != release.version {
            UserDefaults.standard.set(release.version, forKey: Self.seenKey)
            showPopup = true
        }
        #if DEBUG
        if UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["update.autoInstall"] != nil {
            Task { await install() }
        }
        #endif
    }

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable { let name: String; let browserDownloadUrl: String; let size: Int64 }
        let tagName: String
        let body: String?
        let htmlUrl: String
        let assets: [Asset]
    }

    private static func fetchLatest() async -> Release? {
        #if DEBUG
        // `-update.fakeVersion 9.9 -update.fakeDMG <url>`: pretends a newer release exists (to try the screens and the install).
        let args = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        if let v = args["update.fakeVersion"] as? String, let d = args["update.fakeDMG"] as? String, let url = URL(string: d) {
            return Release(version: v, notes: "- Version de test.\n- Rien ne change vraiment.", dmgURL: url, size: 0, pageURL: url)
        }
        #endif
        var request = URLRequest(url: releaseURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let gh = try? decoder.decode(GitHubRelease.self, from: data),
              let asset = gh.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }),
              let dmg = URL(string: asset.browserDownloadUrl),
              let page = URL(string: gh.htmlUrl) else { return nil }
        let version = gh.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        return Release(version: version, notes: gh.body ?? "", dmgURL: dmg, size: asset.size, pageURL: page)
    }

    // MARK: - Installing

    /// Downloads the DMG, checks it, and swaps the app once it has quit. Falls back to the release page
    /// when this build can't replace itself (development build, folder without write access).
    func install() async {
        guard let release = available, !isBusy else { return }
        guard let team = Self.teamID(of: Bundle.main.bundleURL) else {
            NSWorkspace.shared.open(release.pageURL)   // development build: not signed with Developer ID
            return
        }
        let target = Self.installTarget
        let folder = target.deletingLastPathComponent().path
        guard FileManager.default.isWritableFile(atPath: folder),
              !FileManager.default.fileExists(atPath: target.path) || FileManager.default.isWritableFile(atPath: target.path) else {
            NSWorkspace.shared.open(release.pageURL)   // e.g. an app owned by another user: do it by hand
            return
        }

        do {
            phase = .downloading(0)
            let dmg = try await download(release)
            phase = .installing
            let staged = try await Task.detached { try Self.stage(dmg: dmg, team: team, beside: target) }.value
            try Self.relaunch(swapping: target, with: staged)
            NSApp.terminate(nil)
            // A quit can be cancelled (a window that refuses to close…). The new app is already checked and
            // staged, so quit anyway after a moment, saving the playback position like a normal quit would.
            try? await Task.sleep(for: .seconds(4))
            NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
            exit(0)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Where the new app goes: over the running one, or in Applications when this one runs from the DMG / a quarantined spot.
    private static var installTarget: URL {
        let bundle = Bundle.main.bundleURL
        if bundle.path.contains("/AppTranslocation/") || bundle.path.hasPrefix("/Volumes/") {
            return URL(fileURLWithPath: "/Applications/Ghostune.app")
        }
        return bundle
    }

    private func download(_ release: Release) async throws -> URL {
        let job = DownloadJob { [weak self] p in Task { @MainActor in
            if case .downloading = self?.phase { self?.phase = .downloading(p) }
        } }
        let dmg = try await job.run(release.dmgURL)
        if release.size > 0,
           let size = try? FileManager.default.attributesOfItem(atPath: dmg.path)[.size] as? Int64, size != release.size {
            throw UpdateError.incomplete
        }
        return dmg
    }

    /// Mounts the DMG, checks the app inside, and copies it next to `target` (same volume, so the swap is instant).
    nonisolated private static func stage(dmg: URL, team: String, beside target: URL) throws -> URL {
        let fm = FileManager.default
        let mount = fm.temporaryDirectory.appendingPathComponent("ghostune-mount-\(UUID().uuidString)")
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        try run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, dmg.path])
        defer {
            _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
            try? fm.removeItem(at: mount)
            try? fm.removeItem(at: dmg)
        }
        let app = mount.appendingPathComponent("Ghostune.app")
        guard fm.fileExists(atPath: app.path) else { throw UpdateError.noApp }

        // Signed by the same developer as this app, intact, and accepted by Gatekeeper (notarized).
        guard teamID(of: app) == team else { throw UpdateError.wrongSigner }
        do {
            try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
            try run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path])
        } catch { throw UpdateError.untrusted }

        let staged = target.deletingLastPathComponent().appendingPathComponent(".Ghostune-update-\(UUID().uuidString.prefix(8)).app")
        try? fm.removeItem(at: staged)
        try run("/usr/bin/ditto", [app.path, staged.path])
        return staged
    }

    /// A small script waits for this app to quit, swaps the bundles (keeping the old one until the new one is in place) and reopens.
    private static func relaunch(swapping target: URL, with staged: URL) throws {
        let script = """
        #!/bin/sh
        PID="$1"; TARGET="$2"; STAGED="$3"; BAK="$TARGET.old-$$"
        i=0
        while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 150 ]; do sleep 0.2; i=$((i+1)); done
        if kill -0 "$PID" 2>/dev/null; then rm -rf "$STAGED"; exit 1; fi
        if [ -d "$TARGET" ]; then mv "$TARGET" "$BAK" || { rm -rf "$STAGED"; exit 1; }; fi
        if mv "$STAGED" "$TARGET"; then rm -rf "$BAK"; else [ -d "$BAK" ] && mv "$BAK" "$TARGET"; fi
        xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null
        open "$TARGET"
        rm -f "$0"
        """
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ghostune-update-\(UUID().uuidString.prefix(8)).sh")
        try script.write(to: file, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [file.path, String(ProcessInfo.processInfo.processIdentifier), target.path, staged.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
    }

    // MARK: - Helpers

    @discardableResult
    nonisolated private static func run(_ tool: String, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let out = String(decoding: data, as: UTF8.self)
        guard p.terminationStatus == 0 else { throw UpdateError.tool(out) }
        return out
    }

    /// The Developer ID team that signed an app (nil if unsigned or ad hoc).
    nonisolated private static func teamID(of url: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }
}

enum UpdateError: LocalizedError {
    case incomplete, noApp, wrongSigner, untrusted, tool(String)

    var errorDescription: String? {
        switch self {
        case .incomplete: "Le téléchargement est incomplet. Réessaie."
        case .noApp: "Ghostune est introuvable dans l'image disque téléchargée."
        case .wrongSigner: "La mise à jour n'est pas signée par le même développeur : installation annulée."
        case .untrusted: "macOS n'a pas validé la mise à jour : installation annulée."
        case .tool(let output): "L'installation a échoué. \(output.trimmingCharacters(in: .whitespacesAndNewlines))"
        }
    }
}

/// One file download with progress.
private final class DownloadJob: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?

    init(onProgress: @escaping @Sendable (Double) -> Void) { self.onProgress = onProgress }

    func run(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
            continuation = c
            let s = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
            session = s
            s.downloadTask(with: url).resume()
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        guard let c = continuation else { return }
        continuation = nil
        session?.finishTasksAndInvalidate()
        c.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten written: Int64, totalBytesExpectedToWrite total: Int64) {
        if total > 0 { onProgress(Double(written) / Double(total)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
            finish(.failure(URLError(.badServerResponse)))
            return
        }
        // The system deletes `location` when this returns: move it somewhere that stays.
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("Ghostune-update-\(UUID().uuidString.prefix(8)).dmg")
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            finish(.success(dest))
        } catch { finish(.failure(error)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}

import SwiftData
import SwiftUI

/// ⌘, — Ghostune › Réglages.
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("Lecture", image: "Lucide/play") { PlaybackSettings() }
            Tab("Bibliothèque", image: "Lucide/library") { LibrarySettings() }
            Tab("Stockage", image: "Lucide/layers") { StorageSettings() }
            Tab("Moteur", image: "Lucide/settings") { EngineSettings() }
            Tab("Mises à jour", image: "Lucide/refresh-cw") { UpdateSettings() }
        }
        .frame(width: 540)
        .scenePadding()
    }
}

private struct PlaybackSettings: View {
    @Environment(AudioPlayer.self) private var player
    @Environment(LibraryManager.self) private var library
    @AppStorage(LibraryManager.backgroundKey) private var bgMode = "artwork"

    var body: some View {
        Form {
            Picker("Fond du lecteur plein écran", selection: $bgMode) {
                Text("Pochette floutée").tag("artwork")
                Text("Vidéo TikTok en boucle").tag("video")
            }
            .onChange(of: bgMode) { _, mode in if mode == "video" { library.fetchMissingVideos() } }
            if bgMode == "video" && library.videosPending > 0 {
                IconLabel("Spooky télécharge \(library.videosPending) vidéo\(library.videosPending > 1 ? "s" : "")…", icon: "circle-arrow-down")
                    .foregroundStyle(.secondary)
            }

            LabeledContent("Fondu enchaîné") {
                HStack {
                    Slider(value: Binding(get: { player.crossfade }, set: { player.crossfade = $0 }), in: 0...10, step: 1)
                    Text(player.crossfade == 0 ? "Désactivé" : "\(Int(player.crossfade)) s")
                        .monospacedDigit().frame(width: 70, alignment: .trailing)
                }
            }
            Toggle(isOn: Binding(get: { player.normalizeVolume }, set: { player.normalizeVolume = $0 })) {
                Text("Égaliser le volume")
                Text("Tous les sons au même niveau sonore.")
            }

            Section("Égaliseur") {
                EqualizerPanel()
            }
        }
        .formStyle(.grouped)
    }
}

private struct LibrarySettings: View {
    @Environment(LibraryManager.self) private var library
    @Query private var tracks: [Track]
    @Query private var collections: [TTCollection]
    @AppStorage("autoSync") private var autoSync = true

    var body: some View {
        let failed = tracks.filter { $0.status == .failed }.count
        let oldAudio = tracks.filter(\.hasOldAudio).count
        Form {
            Section {
                Toggle(isOn: $autoSync) {
                    Text("Synchroniser automatiquement")
                    Text("Spooky vérifie tes collections à l'ouverture puis régulièrement (au plus toutes les 30 min) et télécharge les nouveaux sons.")
                }
                LabeledContent("Toutes les collections") {
                    HStack {
                        if library.isAutoSyncing { ProgressView().controlSize(.small) }
                        Button("Synchroniser maintenant") { Task { await library.syncAll() } }
                            .disabled(library.isAutoSyncing || collections.isEmpty)
                    }
                }
            }
            Section {
                LabeledContent("Échecs de téléchargement") {
                    HStack {
                        Text("\(failed)").monospacedDigit().foregroundStyle(.secondary)
                        Button("Réessayer") { library.retryAllFailed() }.disabled(failed == 0)
                    }
                }
                if oldAudio > 0 {
                    LabeledContent {
                        Button("Retélécharger (\(oldAudio))") { library.redownloadOldAudio() }
                    } label: {
                        Text("Anciens sons")
                        Text("Ils n'ont que la musique : les retélécharger ajoute le son d'origine de la vidéo.")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct StorageSettings: View {
    @Environment(LibraryManager.self) private var library
    @Environment(AudioPlayer.self) private var player
    @State private var sizes: (sounds: Int64, videos: Int64, artwork: Int64) = (0, 0, 0)
    @State private var confirmVideos = false
    @State private var confirmDelete = false

    private var total: Int64 { sizes.sounds + sizes.videos + sizes.artwork }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)).font(.title2.bold())
                        Text("utilisés").foregroundStyle(.secondary)
                    }
                    StorageBar(parts: [(sizes.sounds, Theme.accent), (sizes.videos, .pink), (sizes.artwork, .blue)])
                        .frame(height: 10)
                    HStack(spacing: 14) {
                        legend("Sons", sizes.sounds, Theme.accent)
                        legend("Vidéos", sizes.videos, .pink)
                        legend("Pochettes", sizes.artwork, .blue)
                    }
                }
                .padding(.vertical, 4)
                LabeledContent("Dossier") {
                    Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([Storage.root]) }
                }
            }
            Section {
                LabeledContent("Vidéos de fond") {
                    Button("Supprimer les vidéos…") { confirmVideos = true }.disabled(sizes.videos == 0)
                }
                LabeledContent("Toute la bibliothèque") {
                    Button("Tout supprimer…", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .confirmationDialog("Supprimer toutes les vidéos de fond ?", isPresented: $confirmVideos) {
            Button("Supprimer les vidéos", role: .destructive) { library.deleteAllVideos(); refresh() }
        } message: { Text("Les sons restent. Les vidéos se retéléchargeront si le fond Vidéo est activé.") }
        .confirmationDialog("Supprimer toutes les collections, playlists et tous les sons ?", isPresented: $confirmDelete) {
            Button("Tout supprimer", role: .destructive) {
                player.pause()
                player.forget(ids: Set(player.queue.map(\.id)))
                library.deleteEverything()
                refresh()
            }
        } message: { Text("Les fichiers sont effacés du Mac. Tes collections TikTok ne sont pas touchées.") }
    }

    private func legend(_ label: String, _ bytes: Int64, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text("\(label) · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func refresh() {
        sizes = (Storage.bytes(in: Storage.media), Storage.bytes(in: Storage.videos), Storage.bytes(in: Storage.artwork))
    }
}

private struct EngineSettings: View {
    @State private var version = "…"
    @State private var usingUpdate = false
    @State private var updating = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Text(version).monospacedDigit().textSelection(.enabled)
                } label: {
                    Text("yt-dlp")
                    Text(usingUpdate ? "Version mise à jour" : "Version intégrée")
                }
                LabeledContent("Mise à jour") {
                    HStack {
                        if updating { ProgressView().controlSize(.small) }
                        Button("Mettre à jour yt-dlp") { Task { await update() } }.disabled(updating)
                    }
                }
                if usingUpdate {
                    LabeledContent("Version intégrée") {
                        Button("Revenir à la version intégrée") {
                            YTDLP.removeUpdatedRelease()
                            message = "Quitte et rouvre Ghostune pour revenir à la version intégrée."
                        }
                    }
                }
                if let message {
                    IconLabel(message, icon: "circle-alert").foregroundStyle(.secondary)
                }
            } footer: {
                Text("Si les téléchargements échouent, TikTok a sans doute changé quelque chose : mets à jour yt-dlp, puis quitte et rouvre Ghostune.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await refresh() }
    }

    private func refresh() async {
        if let v = try? await YTDLP.version() {
            version = v.version
            usingUpdate = v.path.contains("yt-dlp.zip")
        } else {
            version = "indisponible"
        }
    }

    private func update() async {
        updating = true
        defer { updating = false }
        do {
            try await YTDLP.downloadLatestRelease()
            message = "Nouvelle version téléchargée. Quitte Ghostune (⌘Q) et rouvre-la pour l'utiliser."
        } catch {
            message = error.localizedDescription
        }
    }
}

/// Horizontal stacked bar for the storage breakdown.
struct StorageBar: View {
    let parts: [(Int64, Color)]

    var body: some View {
        GeometryReader { geo in
            let total = max(parts.reduce(0) { $0 + $1.0 }, 1)
            HStack(spacing: 2) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                    if p.0 > 0 {
                        Capsule().fill(p.1.gradient)
                            .frame(width: max(4, geo.size.width * CGFloat(p.0) / CGFloat(total)))
                    }
                }
                Spacer(minLength: 0)
            }
            .background(Capsule().fill(.white.opacity(0.08)))
            .clipShape(Capsule())
        }
    }
}

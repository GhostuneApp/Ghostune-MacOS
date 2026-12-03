import SwiftData
import SwiftUI

// MARK: - The sound playing now

struct NowPlayingStage: View {
    @Environment(AudioPlayer.self) private var player
    @Environment(LibraryManager.self) private var library
    @Environment(AppState.self) private var state
    @Query private var collections: [TTCollection]
    @Query private var playlists: [Playlist]
    @Query(sort: \Playlist.updatedAt, order: .reverse) private var recentPlaylists: [Playlist]
    @AppStorage(LibraryManager.backgroundKey) private var bgMode = "artwork"
    @State private var entry: (id: String, track: Track)?
    @State private var newPlaylist = false
    @State private var playlistName = ""

    private var videoMode: Bool { bgMode == "video" }
    private var model: Track? { entry?.id == player.current?.id ? entry?.track : nil }
    /// `videoFileName` is only set once the file is in place, and cleared when videos are deleted.
    private var videoURL: URL? { videoMode ? model?.videoURL : nil }

    @State private var stageSize = CGSize(width: 1000, height: 700)

    var body: some View {
        if let track = player.current {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if videoMode {
                        theatre(track)
                    } else {
                        // Same header as a list page: the sound's art, then its big title.
                        HStack(alignment: .bottom, spacing: 28) {
                            ArtworkView(url: track.artworkURL, size: 232, corner: 8)
                                .shadow(color: .black.opacity(0.5), radius: 24, y: 14)
                                .id(track.id)
                                .transition(.opacity)
                            titleBlock(track)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 32)
                        .padding(.top, 28)
                        .padding(.bottom, 26)

                        actions(track)
                            .padding(.horizontal, 32)
                            .padding(.bottom, 22)
                    }

                    UpNext()
                }
                .padding(.bottom, 24)
            }
            .foregroundStyle(.white)
            .background { StageBackground(tint: track.artworkURL, video: videoURL) }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { stageSize = $0 }
            .animation(.smooth(duration: 0.45), value: videoMode)
            .onChange(of: player.current?.id, initial: true) { _, id in
                entry = id.flatMap { id in library.findTrack(id).map { (id, $0) } }
                if let id, videoMode { library.prioritizeVideo(for: id) }
            }
            .alert("Nouvelle playlist", isPresented: $newPlaylist) {
                TextField("Nom", text: $playlistName)
                Button("Annuler", role: .cancel) {}
                Button("Créer") { if let model { library.createPlaylist(named: playlistName, with: [model.videoID]) } }
            }
        }
    }

    /// Video mode: the TikTok clip is the star. A tall card with its own light spilling over the
    /// whole stage (the blurred clip behind), the title and actions beside it.
    private func theatre(_ track: PlayableTrack) -> some View {
        HStack(alignment: .center, spacing: 44) {
            VideoHero(url: videoURL, track: track, height: min(max(stageSize.height * 0.68, 340), 680),
                      maxWidth: min(620, max(260, stageSize.width * 0.46)))
            VStack(alignment: .leading, spacing: 14) {
                NowPlayingEyebrow()
                titleBlock(track)
                actions(track).padding(.top, 10)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 40)
        .padding(.top, 32)
        .padding(.bottom, 36)
    }

    private func titleBlock(_ track: PlayableTrack) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(track.title)
                .font(.system(size: 56, weight: .heavy))
                .lineLimit(2).minimumScaleFactor(0.5)
                .contentTransition(.opacity)
            HStack(spacing: 6) {
                Text(track.artist).fontWeight(.semibold).foregroundStyle(.white)
                if let model, !model.uploader.isEmpty, model.uploader != track.artist {
                    Text("· @\(model.uploader)")
                }
                if track.duration > 0 { Text("· \(formatTime(track.duration))").monospacedDigit() }
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(.white.opacity(0.8))
            .lineLimit(1)
            contextLine
        }
    }

    /// Where the music comes from; a click opens that list.
    private var contextLine: some View {
        let route = ListRoute(contextKey: player.contextKey)
        return Button { if let route { state.open(route) } } label: {
            HStack(spacing: 6) {
                Icon("layers", size: 13)
                Text(contextTitle).fontWeight(.semibold)
                if player.queue.count > 1 {
                    Text("· \(player.index + 1) sur \(player.queue.count)").monospacedDigit()
                }
            }
            .font(.callout)
            .foregroundStyle(.white.opacity(0.7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(route == nil)
        .help(route == nil ? "" : "Ouvrir la liste")
    }

    private var contextTitle: String {
        switch ListRoute(contextKey: player.contextKey) {
        case .collection(let url): collections.first { $0.sourceURL == url }?.title ?? "Collection"
        case .playlist(let t): playlists.first { $0.createdAt.timeIntervalSinceReferenceDate == t }?.name ?? "Playlist"
        case .favorites: "Titres likés"
        case .all: "Tous les sons"
        case .recent: "Écoutés récemment"
        case nil: "Ta bibliothèque"
        }
    }

    /// The list pages' action row: big play disc, then the sound's own actions.
    private func actions(_ track: PlayableTrack) -> some View {
        HStack(spacing: 18) {
            Button { player.togglePlay() } label: {
                Icon(player.isPlaying ? "pause" : "play", size: 22, filled: true)
                    .foregroundStyle(Theme.accentInk)
                    .offset(x: player.isPlaying ? 0 : 2)
                    .frame(width: 56, height: 56)
                    .background(Theme.accent, in: .circle)
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
            }
            .buttonStyle(.plain)
            .help(player.isPlaying ? "Pause (espace)" : "Lecture (espace)")

            if let model {
                Button { library.toggleFavorite(model) } label: { Icon("heart", size: 24, filled: model.isFavorite) }
                    .buttonStyle(IconButtonStyle(size: 40, lit: model.isFavorite))
                    .help(model.isFavorite ? "Retirer des titres likés" : "Ajouter aux titres likés")
            }

            Button {
                withAnimation(.easeInOut(duration: 0.35)) { bgMode = videoMode ? "artwork" : "video" }
                if videoMode {
                    library.fetchMissingVideos()
                    library.prioritizeVideo(for: track.id)
                }
            } label: { Icon(videoMode ? "film" : "image", size: 22) }
                .buttonStyle(IconButtonStyle(size: 40, lit: videoMode))
                .help(videoMode ? "Afficher la pochette" : "Afficher la vidéo TikTok")

            Menu {
                if let model {
                    Menu("Ajouter à une playlist") {
                        Button("Nouvelle playlist…") { playlistName = ""; newPlaylist = true }
                        if !recentPlaylists.isEmpty { Divider() }
                        ForEach(recentPlaylists) { p in Button(p.name) { library.add(model, to: p) } }
                    }
                    if let url = URL(string: model.sourceURL) { Link("Voir sur TikTok", destination: url) }
                    if model.status == .done {
                        Button("Retélécharger le son") { library.redownload(model) }
                        if let file = model.fileURL {
                            Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                        }
                    }
                    Divider()
                }
                SleepMenu()
            } label: { Icon("ellipsis", size: 22) }
            .menuStyle(.button).buttonStyle(IconButtonStyle(size: 40)).menuIndicator(.hidden).fixedSize()
            .help("Plus d'options")

            Spacer()
        }
    }
}

/// The clip as a tall glass card: rounded, lit from its own colour, with a thin progress line.
/// Hover shows play / pause and full screen; a click elsewhere on the clip goes back to the cover.
/// While the video is still downloading, the cover waits in the same frame, so nothing jumps.
private struct VideoHero: View {
    let url: URL?
    let track: PlayableTrack
    let height: CGFloat
    let maxWidth: CGFloat
    @Environment(AudioPlayer.self) private var player
    @Environment(AppState.self) private var state
    @State private var aspect: CGFloat = 9.0 / 16
    @State private var hover = false
    @AppStorage(LibraryManager.backgroundKey) private var bgMode = "artwork"

    var body: some View {
        let w = min(height * aspect, maxWidth)
        let h = w / aspect
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let glow = track.artworkURL.map { ArtworkColor.color(for: $0) } ?? Theme.accent
        ZStack {
            if let url {
                LoopingVideo(url: url, clock: { [player] in (player.livePosition, player.isPlaying, player.rate) },
                             onAspect: { a in withAnimation(.smooth(duration: 0.4)) { aspect = min(max(a, 0.5), 1.9) } })
                    .id(url)
                    .transition(.opacity)
            } else {
                waiting(width: w).transition(.opacity)
            }
        }
        .frame(width: w, height: h)
        .overlay(alignment: .bottom) { progress(width: w) }
        .overlay { controls }
        .clipShape(shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.32), .white.opacity(0.04)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .shadow(color: glow.opacity(0.5), radius: 50, y: 20)
        .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
        // Paused, the card settles back a little; playing, it comes forward.
        .scaleEffect(player.isPlaying ? 1 : 0.965)
        .animation(.spring(duration: 0.5, bounce: 0.25), value: player.isPlaying)
        .animation(.smooth(duration: 0.4), value: url)
        .contentShape(shape)
        .onHover { h in withAnimation(.easeOut(duration: 0.18)) { hover = h } }
        .onTapGesture { withAnimation(.smooth(duration: 0.4)) { bgMode = "artwork" } }
        .help("Cliquer pour revenir à la pochette")
    }

    private func progress(width w: CGFloat) -> some View {
        let frac = player.duration > 0 ? min(max(player.currentTime / player.duration, 0), 1) : 0
        let track = w - 32
        return ZStack(alignment: .bottom) {
            LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom)
                .frame(height: 80)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22))
                Capsule().fill(.white).frame(width: max(3, track * frac))
                    .shadow(color: .white.opacity(0.6), radius: 4)
                    .animation(.linear(duration: 0.25), value: frac)
            }
            .frame(width: track, height: 3)
            .padding(.bottom, 16)
        }
        .allowsHitTesting(false)
    }

    private var controls: some View {
        ZStack {
            Color.black.opacity(hover ? 0.22 : 0)
            Button { player.togglePlay() } label: {
                Icon(player.isPlaying ? "pause" : "play", size: 26, filled: true)
                    .offset(x: player.isPlaying ? 0 : 2)
                    .frame(width: 66, height: 66)
                    .background(.black.opacity(0.38), in: .circle)
                    .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .opacity(hover || !player.isPlaying ? 1 : 0)
            .scaleEffect(hover || !player.isPlaying ? 1 : 0.85)
            .help(player.isPlaying ? "Pause (espace)" : "Lecture (espace)")
            VStack {
                HStack {
                    Spacer()
                    Button { state.showFullscreen = true } label: {
                        Icon("maximize-2", size: 15)
                            .frame(width: 34, height: 34)
                            .background(.black.opacity(0.38), in: .circle)
                            .overlay(Circle().strokeBorder(.white.opacity(0.2), lineWidth: 1))
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .help("Plein écran (⇧⌘F)")
                }
                Spacer()
            }
            .padding(12)
            .opacity(hover ? 1 : 0)
        }
        .foregroundStyle(.white)
        .animation(.easeOut(duration: 0.2), value: player.isPlaying)
    }

    /// Cover on its own blurred colour, with a quiet "on its way" chip.
    private func waiting(width w: CGFloat) -> some View {
        ZStack {
            Theme.card
            if let tint = track.artworkURL, let image = ImageCache.blurred(tint) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
            }
            Color.black.opacity(0.2)
            ArtworkView(url: track.artworkURL, size: w * 0.62, corner: 12)
                .shadow(color: .black.opacity(0.45), radius: 20, y: 10)
            VStack {
                Spacer()
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Vidéo en préparation…")
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.black.opacity(0.45), in: .capsule)
                .padding(.bottom, 34)
            }
        }
    }
}

/// Small accent "EN LECTURE" label with three bouncing bars while the music plays.
private struct NowPlayingEyebrow: View {
    @Environment(AudioPlayer.self) private var player

    var body: some View {
        HStack(spacing: 8) {
            EqualizerBars(active: player.isPlaying).frame(width: 13, height: 12)
            Text(player.isPlaying ? "EN LECTURE" : "EN PAUSE")
                .font(.caption.weight(.bold))
                .tracking(1.6)
                .contentTransition(.opacity)
        }
        .foregroundStyle(Theme.accent)
        .animation(.easeOut(duration: 0.2), value: player.isPlaying)
    }
}

struct EqualizerBars: View {
    let active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !active)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(0..<3, id: \.self) { i in
                        let wave = abs(sin(t * (3.6 + Double(i) * 1.7) + Double(i) * 1.3))
                        Capsule()
                            .frame(height: active ? geo.size.height * (0.3 + 0.7 * wave) : geo.size.height * 0.3)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }
}

/// "À suivre": the next sounds of the queue, in the same rows as a list page.
private struct UpNext: View {
    @Environment(AudioPlayer.self) private var player
    @Environment(AppState.self) private var state
    private let limit = 30

    var body: some View {
        let upcoming = Array(player.upcoming.prefix(limit))
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("À suivre").font(.title2.bold())
                if !player.upcoming.isEmpty {
                    Text(sonsLabel(player.upcoming.count)).font(.callout).foregroundStyle(Theme.textSecondary).monospacedDigit()
                }
                Spacer()
                Button(state.showQueue ? "Masquer la file" : "Modifier la file") { state.showQueue.toggle() }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 10)

            if upcoming.isEmpty {
                Text(player.repeatMode == .all ? "La liste reprendra au début." : "Rien après ce son.")
                    .font(.callout).foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 32)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(upcoming.enumerated()), id: \.offset) { offset, t in
                        UpNextRow(number: offset + 1, track: t,
                                  play: { player.jump(toUpcoming: offset) },
                                  remove: { player.removeUpcoming(at: IndexSet(integer: offset)) })
                    }
                }
                .padding(.horizontal, 16)
                if player.upcoming.count > limit {
                    Button("Voir les \(player.upcoming.count - limit) autres dans la file") { state.showQueue = true }
                        .buttonStyle(.plain).font(.callout.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 32).padding(.top, 10)
                }
            }
        }
    }
}

private struct UpNextRow: View {
    let number: Int
    let track: PlayableTrack
    let play: () -> Void
    let remove: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                if hover {
                    Button(action: play) { Icon("play", size: 14, filled: true).foregroundStyle(.white) }
                        .buttonStyle(.plain).help("Lire maintenant")
                } else {
                    Text("\(number)").font(.body.monospacedDigit()).foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(width: 28, alignment: .trailing)
            HStack(spacing: 12) {
                ArtworkView(url: track.artworkURL, size: 40, corner: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.body.weight(.medium)).lineLimit(1)
                    Text(track.artist).font(.callout).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(formatTime(track.duration)).font(.callout.monospacedDigit()).foregroundStyle(Theme.textSecondary)
                .frame(width: 48, alignment: .trailing)
            ZStack {
                if hover {
                    Button(action: remove) { Icon("x", size: 15).foregroundStyle(Theme.textSecondary) }
                        .buttonStyle(.plain).help("Retirer de la file")
                }
            }
            .frame(width: 24)
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background(hover ? Color.white.opacity(0.07) : .clear, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onTapGesture(count: 2, perform: play)
        .onHover { hover = $0 }
    }
}

/// The stage ground: the TikTok clip looping, or the artwork's colour fading into the night.
struct StageBackground: View {
    @Environment(AudioPlayer.self) private var player
    let tint: URL?
    var video: URL? = nil

    var body: some View {
        ZStack {
            Theme.background
            if let video {
                // The clip's light, not the clip: a tiny blurred copy stretched over the stage,
                // so the colours breathe with the video. Edges and bottom melt into the night.
                LoopingVideo(url: video, clock: { [player] in (player.livePosition, player.isPlaying, player.rate) }, style: .ambient)
                    .id(video)
                    .opacity(0.9)
                    .transition(.opacity)
                RadialGradient(colors: [.clear, Theme.background.opacity(0.7)], center: UnitPoint(x: 0.3, y: 0.3),
                               startRadius: 60, endRadius: 1000)
                LinearGradient(stops: [.init(color: Theme.background.opacity(0.1), location: 0),
                                       .init(color: Theme.background.opacity(0.35), location: 0.45),
                                       .init(color: Theme.background, location: 0.95)],
                               startPoint: .top, endPoint: .bottom)
            } else if let tint {
                let color = ArtworkColor.color(for: tint)
                LinearGradient(colors: [color, color.opacity(0.5), Theme.background], startPoint: .top, endPoint: .bottom)
                    .id("tint-\(tint.path)")
                    .transition(.opacity)
                if let image = ImageCache.blurred(tint) {
                    // Pre-blurred small image, stretched: costs nothing per frame.
                    GeometryReader { geo in
                        Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height).clipped()
                            .opacity(0.28)
                            .mask(LinearGradient(colors: [.black, .black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))
                    }
                    .id(tint)
                    .transition(.opacity)
                }
            } else {
                LinearGradient(colors: [Theme.night, Theme.background], startPoint: .top, endPoint: .bottom)
            }
        }
        .animation(.easeInOut(duration: 0.5), value: tint)
        .animation(.easeInOut(duration: 0.5), value: video)
        .ignoresSafeArea(edges: .top)
    }
}

// MARK: - A list lifted off the shelf

struct ListStage: View {
    let route: ListRoute
    @Environment(AudioPlayer.self) private var player
    @Environment(LibraryManager.self) private var library
    @Environment(AppState.self) private var state
    @Query private var tracks: [Track]
    @Query private var collections: [TTCollection]
    @Query private var playlists: [Playlist]
    @State private var syncing = false
    @State private var editing = false
    @State private var confirmDelete = false
    @State private var stageSize = CGSize(width: 1000, height: 700)
    @AppStorage(LibraryManager.backgroundKey) private var bgMode = "artwork"

    private var videoMode: Bool { bgMode == "video" }
    /// This list is the one playing: in video mode its header shows the playing sound's clip.
    private var listIsCurrent: Bool { player.current != nil && player.contextKey == route.contextKey }
    private var playingVideo: URL? {
        guard videoMode, listIsCurrent, let id = player.current?.id else { return nil }
        return tracks.first { $0.videoID == id }?.videoURL
    }

    private var collection: TTCollection? {
        if case .collection(let url) = route { return collections.first { $0.sourceURL == url } }
        return nil
    }
    private var playlist: Playlist? {
        if case .playlist(let t) = route { return playlists.first { $0.createdAt.timeIntervalSinceReferenceDate == t } }
        return nil
    }

    private var info: ListInfo? {
        switch route {
        case .favorites: .liked(tracks)
        case .all: .all(tracks)
        case .recent: .recent(tracks)
        case .collection: collection.map { .collection($0, tracks) }
        case .playlist: playlist.map { .playlist($0, tracks) }
        }
    }

    var body: some View {
        if let info {
            let playable = info.tracks.compactMap(\.playable)
            let total = playable.reduce(0) { $0 + $1.duration }
            let listIsPlaying = player.contextKey == route.contextKey && player.isPlaying
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Spotify-like header: big cover, big title, details; it scrolls away with the list.
                    // In video mode, while this list plays, the clip takes the cover's place: same page, same spot.
                    HStack(alignment: .bottom, spacing: 26) {
                        if videoMode, listIsCurrent, let current = player.current {
                            VideoHero(url: playingVideo, track: current,
                                      height: min(max(stageSize.height * 0.5, 280), 520),
                                      maxWidth: min(520, max(240, stageSize.width * 0.4)))
                                .transition(.opacity.combined(with: .scale(scale: 0.95)))
                        } else {
                            ListArt(info: info, size: 200)
                                .shadow(color: .black.opacity(0.5), radius: 24, y: 14)
                                .transition(.opacity)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            Text(info.title).font(.system(size: 56, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.5)
                            Text([info.subtitle, total > 0 ? durationText(total) : nil].compactMap { $0 }.joined(separator: " · "))
                                .font(.callout.weight(.medium)).foregroundStyle(.white.opacity(0.8)).monospacedDigit()
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 32)
                    .padding(.top, 28)
                    .padding(.bottom, 26)

                    // Action row: the big play disc, shuffle, list actions.
                    HStack(spacing: 18) {
                        Button {
                            if player.contextKey == route.contextKey, player.current != nil { player.togglePlay() }
                            else { player.play(playable, shuffled: false, context: route.contextKey) }
                        } label: {
                            Icon(listIsPlaying ? "pause" : "play", size: 22, filled: true)
                                .foregroundStyle(Theme.accentInk)
                                .offset(x: listIsPlaying ? 0 : 2)
                                                                .frame(width: 56, height: 56)
                                .background(Theme.accent, in: .circle)
                                .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
                        }
                        .buttonStyle(.plain)
                        .help(listIsPlaying ? "Pause" : "Lecture")
                        Button { player.play(playable, shuffled: true, context: route.contextKey) } label: {
                            Icon("shuffle", size: 24)
                        }
                        .buttonStyle(IconButtonStyle(size: 40))
                        .font(.system(size: 22, weight: .semibold))
                        .help("Lecture aléatoire")
                        Button {
                            withAnimation(.smooth(duration: 0.4)) { bgMode = videoMode ? "artwork" : "video" }
                            if videoMode {
                                library.fetchMissingVideos()
                                if listIsCurrent, let id = player.current?.id { library.prioritizeVideo(for: id) }
                            }
                        } label: { Icon(videoMode ? "film" : "image", size: 20) }
                        .buttonStyle(IconButtonStyle(size: 34, lit: videoMode))
                        .help(videoMode ? "Afficher la pochette" : "Afficher la vidéo TikTok du son en cours")
                        actions
                            .font(.system(size: 20, weight: .semibold))
                        Spacer()
                    }
                    .disabled(playable.isEmpty)
                    .padding(.horizontal, 32)
                    .padding(.bottom, 18)

                    if info.tracks.isEmpty {
                        EmptyList(route: route).frame(height: 260)
                    } else {
                        SoundList(tracks: info.tracks, playContext: route.contextKey,
                                  removeLabel: removeLabel, onRemove: onRemove,
                                  pinnedFill: info.tint.map { ArtworkColor.color(for: $0) } ?? Theme.night)
                    }
                }
                .padding(.bottom, 24)
            }
            .foregroundStyle(.white)
            .background { StageBackground(tint: info.tint, video: playingVideo) }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { stageSize = $0 }
            .animation(.smooth(duration: 0.4), value: videoMode)
            .onChange(of: player.current?.id, initial: true) { _, id in
                if let id, videoMode, listIsCurrent { library.prioritizeVideo(for: id) }
            }
            .sheet(isPresented: $editing) { editSheet(info) }
            .confirmationDialog("Supprimer la playlist « \(info.title) » ?", isPresented: $confirmDelete) {
                Button("Supprimer", role: .destructive) {
                    if let playlist { state.showPlayer(); library.delete(playlist) }
                }
            } message: { Text("Les sons restent dans ta bibliothèque.") }
        } else {
            ContentUnavailableView { IconLabel("Cette liste n'existe plus", icon: "folder-x", size: 28) }
                .background { StageBackground(tint: nil) }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if let collection {
            Button { Task { syncing = true; await library.sync(collection); syncing = false } } label: {
                if syncing { ProgressView().controlSize(.small) } else { Icon("refresh-cw", size: 20) }
            }
            .buttonStyle(IconButtonStyle(size: 34))
            .help(collection.lastSync.map { "Synchroniser avec TikTok (dernière synchro \($0.formatted(.relative(presentation: .named))))" } ?? "Synchroniser avec TikTok")
            .disabled(syncing)
            Menu {
                Button("Modifier le titre, la pochette, l'ordre…") { editing = true }
                if !collection.hiddenIDs.isEmpty {
                    Button("Remettre les sons retirés (\(collection.hiddenIDs.count))") {
                        Task { syncing = true; await library.restoreHidden(in: collection); syncing = false }
                    }
                }
                Button("Réessayer les échecs") { library.retryAllFailed() }
                if let url = URL(string: collection.sourceURL) { Link("Ouvrir dans TikTok", destination: url) }
            } label: { Icon("ellipsis", size: 20) }
            .menuStyle(.button).buttonStyle(IconButtonStyle(size: 34)).menuIndicator(.hidden).fixedSize()
            .help("Plus d'options")
        } else if playlist != nil {
            Button { editing = true } label: { Icon("pencil", size: 20) }
                .buttonStyle(IconButtonStyle(size: 34))
                .help("Modifier le titre, la pochette, l'ordre")
            Button { confirmDelete = true } label: { Icon("trash-2", size: 20) }
                .buttonStyle(IconButtonStyle(size: 34))
                .help("Supprimer la playlist")
        }
    }

    private var removeLabel: String? {
        if collection != nil { return "Retirer de la collection" }
        if playlist != nil { return "Retirer de la playlist" }
        return nil
    }

    private var onRemove: (([Track]) -> Void)? {
        if let collection {
            return { removed in
                let ids = Set(removed.map(\.videoID))
                library.applyEdits(to: collection, title: collection.title, cover: .keep,
                                   orderedIDs: collection.trackIDs.filter { !ids.contains($0) })
            }
        }
        if let playlist { return { removed in library.remove(ids: removed.map(\.videoID), from: playlist) } }
        return nil
    }

    @ViewBuilder
    private func editSheet(_ info: ListInfo) -> some View {
        if let collection {
            EditListSheet(kind: "la collection", initialTitle: collection.title, coverURL: collection.coverURL, tracks: info.tracks) { t, c, ids in
                library.applyEdits(to: collection, title: t, cover: c, orderedIDs: ids)
            }
        } else if let playlist {
            EditListSheet(kind: "la playlist", initialTitle: playlist.name, coverURL: playlist.coverURL, tracks: info.tracks) { t, c, ids in
                library.applyEdits(to: playlist, title: t, cover: c, orderedIDs: ids)
            }
        }
    }
}

private struct EmptyList: View {
    let route: ListRoute

    var body: some View {
        VStack(spacing: 12) {
            Image("Spooky").resizable().frame(width: 72, height: 72)
                .clipShape(.rect(cornerRadius: 18, style: .continuous))
                .shadow(color: Theme.accent.opacity(0.5), radius: 18, y: 6)
            Text(message).font(.callout).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var message: String {
        switch route {
        case .favorites: "Les sons que tu aimes apparaissent ici. Clique le cœur sous un son en lecture."
        case .recent: "Les sons que tu écoutes s'ajoutent ici."
        case .playlist: "Glisse des sons sur cette playlist dans l'étagère, ou fais un clic droit sur un son › Ajouter à une playlist."
        default: "Spooky n'a encore rien rangé ici."
        }
    }
}

/// Compact "what's playing" capsule on a list or search stage; a click brings the playing sound back to the stage.
struct NowPlayingPill: View {
    @Environment(AudioPlayer.self) private var player
    @Environment(AppState.self) private var state
    @State private var hover = false

    var body: some View {
        if let track = player.current {
            HStack(spacing: 10) {
                Button { state.showPlayer() } label: {
                    HStack(spacing: 10) {
                        ArtworkView(url: track.artworkURL, size: 38, corner: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title).font(.callout.weight(.semibold)).lineLimit(1)
                            Text(track.artist).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
                        }
                        .frame(maxWidth: 170, alignment: .leading)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Revenir au son en cours (⌘L)")
                Button { player.togglePlay() } label: {
                    Icon(player.isPlaying ? "pause" : "play", size: 12, filled: true)
                        .foregroundStyle(Theme.background)
                                                .frame(width: 30, height: 30)
                        .background(.white, in: .circle)
                }
                .buttonStyle(.plain)
                .help(player.isPlaying ? "Pause (espace)" : "Lecture (espace)")
            }
            .padding(6).padding(.trailing, 4)
            .background(hover ? Theme.row : Theme.card.opacity(0.92), in: .capsule)
            .onHover { hover = $0 }
            .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        }
    }
}

// MARK: - Search

struct SearchStage: View {
    let query: String
    @Environment(AppState.self) private var state
    @Query(sort: \Track.addedAt, order: .reverse) private var tracks: [Track]
    @Query(sort: \TTCollection.createdAt, order: .reverse) private var collections: [TTCollection]
    @Query(sort: \Playlist.updatedAt, order: .reverse) private var playlists: [Playlist]

    var body: some View {
        let matches = tracks.filter {
            $0.displayTitle.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query)
                || $0.uploader.localizedCaseInsensitiveContains(query) || $0.title.localizedCaseInsensitiveContains(query)
        }
        let lists = collections.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.owner.localizedCaseInsensitiveContains(query) }
            .map { ListInfo.collection($0, tracks) }
            + playlists.filter { $0.name.localizedCaseInsensitiveContains(query) }.map { ListInfo.playlist($0, tracks) }

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("« \(query) »").font(.system(size: 34, weight: .heavy)).lineLimit(1)
                    Text(matches.isEmpty ? "Aucun son trouvé" : sonsLabel(matches.count))
                        .font(.callout).foregroundStyle(Theme.textSecondary).monospacedDigit()
                }
                Spacer(minLength: 16)
            }
            .padding(.horizontal, 40).padding(.top, 18).padding(.bottom, 14)

            if !lists.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(lists, id: \.route) { info in
                            Button { state.open(info.route) } label: {
                                HStack(spacing: 8) {
                                    ListArt(info: info, size: 30)
                                    Text(info.title).font(.callout.weight(.semibold)).lineLimit(1)
                                }
                                .padding(.leading, 4).padding(.trailing, 12).padding(.vertical, 4)
                                .background(Theme.row, in: .capsule)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 40)
                }
                .scrollIndicators(.never)
                .padding(.bottom, 14)
            }

            if matches.isEmpty {
                VStack(spacing: 10) {
                    Icon("search", size: 30).foregroundStyle(Theme.textSecondary)
                    Text("Essaie un titre, un artiste ou un @créateur.").foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView { SoundList(tracks: matches, playContext: nil).padding(.bottom, 24) }
            }
        }
        .foregroundStyle(.white)
        .background { StageBackground(tint: nil) }
    }
}

// MARK: - Nothing playing

struct WelcomeStage: View {
    @Environment(AppState.self) private var state
    @Environment(AudioPlayer.self) private var player
    @Query private var tracks: [Track]

    var body: some View {
        let done = tracks.filter { $0.status == .done }
        HStack(spacing: 44) {
            Image("Spooky").resizable().frame(width: 168, height: 168)
                .clipShape(.rect(cornerRadius: 40, style: .continuous))
                .shadow(color: Theme.accent.opacity(0.5), radius: 28, y: 10)
            VStack(alignment: .leading, spacing: 14) {
                if tracks.isEmpty {
                    Text("Tes sons TikTok, rangés comme ta musique").font(.system(size: 34, weight: .heavy))
                    VStack(alignment: .leading, spacing: 10) {
                        step(1, "Dans TikTok, ouvre **Profil › Favoris › Collections** et rends la collection **publique**.")
                        step(2, "Copie son lien, ou partage-la depuis Safari vers **Ghostune**.")
                        step(3, "Colle le lien ici : Spooky télécharge chaque son sur ton Mac.")
                    }
                    Button { state.showAddCollection = true } label: { IconLabel("Ajouter une collection", icon: "plus") }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        .padding(.top, 8)
                } else {
                    Text("Rien en lecture").font(.system(size: 34, weight: .heavy))
                    Text("Choisis une liste sur l'étagère, ou laisse Spooky mélanger tes \(sonsLabel(done.count)).")
                        .font(.title3).foregroundStyle(Theme.textSecondary)
                    Button { player.play(done.compactMap(\.playable), shuffled: true, context: ListRoute.all.contextKey) } label: {
                        IconLabel("Mix aléatoire", icon: "shuffle")
                    }
                    .buttonStyle(PillButtonStyle(prominent: true))
                    .disabled(done.isEmpty)
                    .padding(.top, 8)
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
        }
        .foregroundStyle(.white)
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { StageBackground(tint: nil) }
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.caption.bold()).monospacedDigit().foregroundStyle(Theme.accentInk)
                .frame(width: 22, height: 22).background(Theme.accent, in: .circle)
            Text(text).font(.title3).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

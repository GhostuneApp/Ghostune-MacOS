import SwiftData
import SwiftUI

/// The window: a stage for the sound playing now (or the list opened from the shelf), and the shelf of lists beneath it.
struct RootView: View {
    @Environment(AudioPlayer.self) private var player
    @Environment(LibraryManager.self) private var library
    @Environment(AppState.self) private var state
    @Environment(Updater.self) private var updater
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("library.width") private var libraryWidth: Double = 300
    @AppStorage("library.collapsed") private var libraryCollapsed = false

    static let collapsedWidth: Double = 76
    static let minWidth: Double = 240
    static let maxWidth: Double = 460
    /// Dragging the edge narrower than this folds the library down to its covers.
    static let collapseBelow: Double = 170

    private func toggleLibrary() {
        withAnimation(.spring(duration: 0.3)) { libraryCollapsed.toggle() }
    }

    var body: some View {
        @Bindable var state = state
        // Spotify-like: the library in a resizable left panel, the stage beside it, the player bar across the bottom.
        VStack(spacing: 0) {
            // New version waiting (see Updater): a slim bar across the very top of the window.
            if updater.bannerVisible {
                UpdateBanner().transition(.move(edge: .top).combined(with: .opacity))
            }
            HStack(spacing: 0) {
                LibrarySidebar(collapsed: libraryCollapsed) { toggleLibrary() }
                    .frame(width: libraryCollapsed ? Self.collapsedWidth : libraryWidth)
                ResizeHandle(width: $libraryWidth, collapsed: $libraryCollapsed,
                             range: Self.minWidth...Self.maxWidth, collapseBelow: Self.collapseBelow)
                stage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(.rect(cornerRadius: 10, style: .continuous))
                // The queue, in the same raised-card style as the library on the left.
                if state.showQueue {
                    QueueView()
                        .frame(width: 320)
                        .padding(.leading, 8)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding([.horizontal, .top], 8)
            PlayerBar()
        }
        .background(Theme.background)
        .ignoresSafeArea()
        .overlay {
            if state.showFullscreen {
                FullscreenPlayer().transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: state.showFullscreen)
        .animation(.easeOut(duration: 0.2), value: state.showSettings)
        .animation(.spring(duration: 0.35), value: state.showQueue)
        .animation(.spring(duration: 0.35), value: updater.bannerVisible)
        .sheet(isPresented: $state.showAddCollection) { AddCollectionSheet() }
        .sheet(isPresented: $state.showNewPlaylist) { NewPlaylistSheet() }
        .sheet(isPresented: $state.showEqualizer) { EqualizerSheet() }
        .onOpenURL { handle($0) }
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard phase == .active else { return }
            library.fetchMissingVideos()
            Task { await library.autoSync() }
        }
        // A Mac stays open for days: check the collections now and then (autoSync waits 30 min between syncs).
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10 * 60))
                await library.autoSync()
            }
        }
        .alert("Spooky a un souci", isPresented: Binding(get: { library.lastError != nil }, set: { if !$0 { library.lastError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(library.lastError ?? "") }
    }

    @ViewBuilder
    private var stage: some View {
        if state.showSettings {
            SettingsView()
                .transition(.opacity)
        } else if !state.searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            SearchStage(query: state.searchText.trimmingCharacters(in: .whitespaces))
                .transition(.opacity)
        } else if let route = state.opened {
            ListStage(route: route)
                .id(route)
                .transition(.opacity)
        } else if player.current != nil {
            NowPlayingStage()
                .transition(.opacity)
        } else {
            WelcomeStage()
                .transition(.opacity)
        }
    }

    /// ghostune://add?url=<lien TikTok> (share extension, Raccourcis) — tiktokplayer:// works too, like on iPhone.
    private func handle(_ url: URL) {
        guard url.host() == "add",
              let link = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value
        else { return }
        NSApp.activate()
        state.importLink(link, library: library)
    }
}

// MARK: - What a list is

/// Everything the shelf and the stage show about one list, resolved from the library.
struct ListInfo {
    let route: ListRoute
    let title: String
    let subtitle: String
    let cover: URL?
    let symbol: String?
    let symbolColors: [Color]
    let tracks: [Track]

    var artworks: [URL?] { tracks.prefix(4).map(\.artworkURL) }
    /// Colour of the stage when this list is open.
    var tint: URL? { cover ?? tracks.lazy.compactMap(\.artworkURL).first }

    static let likedColors = [Color(red: 1.0, green: 0.3, blue: 0.75), Theme.accent]
    static let recentColors = [Color(red: 0.2, green: 0.55, blue: 1.0), Theme.accent]

    static func liked(_ all: [Track]) -> ListInfo {
        let t = all.filter(\.isFavorite).sorted { ($0.favoritedAt ?? .distantPast) > ($1.favoritedAt ?? .distantPast) }
        return ListInfo(route: .favorites, title: "Titres likés", subtitle: sonsLabel(t.count), cover: nil,
                        symbol: "heart", symbolColors: likedColors, tracks: t)
    }

    static func all(_ all: [Track]) -> ListInfo {
        let t = all.sorted { $0.addedAt > $1.addedAt }
        return ListInfo(route: .all, title: "Tous les sons", subtitle: sonsLabel(t.filter { $0.status == .done }.count), cover: nil,
                        symbol: "music", symbolColors: [Theme.secondary, Theme.accent], tracks: t)
    }

    static func recent(_ all: [Track]) -> ListInfo {
        let t = all.filter { $0.lastPlayedAt != nil }.sorted { $0.lastPlayedAt! > $1.lastPlayedAt! }.prefix(100)
        return ListInfo(route: .recent, title: "Écoutés récemment", subtitle: t.isEmpty ? "Rien encore" : sonsLabel(t.count), cover: nil,
                        symbol: "history", symbolColors: recentColors, tracks: Array(t))
    }

    static func collection(_ c: TTCollection, _ all: [Track]) -> ListInfo {
        ListInfo(route: .collection(c.sourceURL), title: c.title,
                 subtitle: c.owner.isEmpty ? sonsLabel(c.trackIDs.count) : "@\(c.owner) · \(sonsLabel(c.trackIDs.count))",
                 cover: c.coverURL, symbol: nil, symbolColors: [], tracks: lookup(all, c.trackIDs))
    }

    static func playlist(_ p: Playlist, _ all: [Track]) -> ListInfo {
        ListInfo(route: .playlist(p.createdAt.timeIntervalSinceReferenceDate), title: p.name,
                 subtitle: "Playlist · \(sonsLabel(p.trackIDs.count))", cover: p.coverURL, symbol: nil, symbolColors: [],
                 tracks: lookup(all, p.trackIDs))
    }
}

/// A list's cover at any size: its symbol square, custom image, or artwork mosaic.
struct ListArt: View {
    let info: ListInfo
    var size: CGFloat

    var body: some View {
        if let symbol = info.symbol {
            SymbolCover(symbol: symbol, size: size, colors: info.symbolColors)
        } else {
            ListCover(cover: info.cover, urls: info.artworks, size: size, corner: size * 0.06)
        }
    }
}

/// The draggable edge between the library and the stage (like Spotify): drag to resize,
/// drag far left to fold the library to its covers, drag back out to unfold it. Double-click toggles.
private struct ResizeHandle: View {
    @Binding var width: Double
    @Binding var collapsed: Bool
    let range: ClosedRange<Double>
    let collapseBelow: Double
    @State private var start: Double?
    @State private var hover = false

    var body: some View {
        Rectangle()
            .fill(.clear)
            .frame(width: 8)
            .overlay {
                Capsule()
                    .fill(.white.opacity(hover || start != nil ? 0.35 : 0))
                    .frame(width: 2)
                    .padding(.vertical, 12)
            }
            .contentShape(.rect)
            .onHover { inside in
                hover = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { g in
                        let base = start ?? (collapsed ? RootView.collapsedWidth : width)
                        if start == nil { start = base }
                        let proposed = base + g.translation.width
                        if proposed < collapseBelow {
                            if !collapsed { withAnimation(.spring(duration: 0.25)) { collapsed = true } }
                        } else {
                            if collapsed { withAnimation(.spring(duration: 0.25)) { collapsed = false } }
                            width = min(max(proposed, range.lowerBound), range.upperBound)
                        }
                    }
                    .onEnded { _ in start = nil }
            )
            .onTapGesture(count: 2) { withAnimation(.spring(duration: 0.3)) { collapsed.toggle() } }
            .help("Faire glisser pour redimensionner la bibliothèque")
            .animation(.easeOut(duration: 0.15), value: hover)
    }
}

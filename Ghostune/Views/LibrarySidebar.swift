import SwiftData
import SwiftUI

/// Spotify-like library panel on the left: filters, search, then every list as a row (cover, title, details).
struct LibrarySidebar: View {
    /// Folded down to a column of covers (drag the edge, or click the library icon).
    var collapsed = false
    var toggle: () -> Void = {}
    @Environment(AppState.self) private var state
    @Environment(LibraryManager.self) private var library
    @Environment(AudioPlayer.self) private var player
    @Query(sort: \TTCollection.createdAt, order: .reverse) private var collections: [TTCollection]
    @Query(sort: \Playlist.updatedAt, order: .reverse) private var playlists: [Playlist]
    @Query private var tracks: [Track]
    @State private var filter: Filter = .all
    @State private var renaming: Playlist?
    @State private var newName = ""
    @State private var deletingCollection: TTCollection?
    @State private var deletingPlaylist: Playlist?
    @FocusState private var searchFocused: Bool
    @State private var showAddMenu = false

    enum Filter: String, CaseIterable { case all = "Tout", collections = "Collections", playlists = "Playlists" }

    var body: some View {
        @Bindable var state = state
        if collapsed { compact } else { expanded($state.searchText) }
    }

    /// Folded library: the library button, add, then every list as a cover with its name in a tooltip.
    private var compact: some View {
        VStack(spacing: 10) {
            Button(action: toggle) { Icon("library", size: 20) }
                .buttonStyle(IconButtonStyle(size: 36))
                .help("Déplier la bibliothèque")
            addMenu
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(allLists, id: \.route) { info in
                        Button { open(info) } label: {
                            ListArt(info: info, size: 48)
                                .overlay {
                                    if isPlaying(info) {
                                        RoundedRectangle(cornerRadius: 4).fill(.black.opacity(0.45))
                                        PlayingBars(size: 16, animating: player.isPlaying).foregroundStyle(Theme.accent)
                                    }
                                }
                                .padding(4)
                                .background(isOpen(info) ? Color.white.opacity(0.12) : .clear, in: .rect(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .help(info.title)
                    }
                }
                .padding(.vertical, 6)
            }
            .scrollIndicators(.never)
            Spacer(minLength: 0)
            Button { state.showQueue.toggle() } label: { Icon("list-music", size: 17) }
                .buttonStyle(IconButtonStyle(size: 30, lit: state.showQueue))
                .help("File d'attente")
            Button { state.showSettings.toggle() } label: { Icon("settings", size: 17) }
                .buttonStyle(IconButtonStyle(size: 30, lit: state.showSettings))
                .help("Réglages")
        }
        .padding(.top, 38)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.card, in: .rect(cornerRadius: 10, style: .continuous))
    }

    private var allLists: [ListInfo] {
        [ListInfo.liked(tracks), ListInfo.all(tracks), ListInfo.recent(tracks)]
            + collections.map { ListInfo.collection($0, tracks) }
            + playlists.map { ListInfo.playlist($0, tracks) }
    }

    private func isOpen(_ info: ListInfo) -> Bool { state.opened == info.route && state.searchText.isEmpty }
    private func isPlaying(_ info: ListInfo) -> Bool { player.contextKey == info.route.contextKey && player.current != nil }
    private func open(_ info: ListInfo) { state.open(isOpen(info) ? nil : info.route) }

    private var addMenu: some View {
        Button { showAddMenu.toggle() } label: { Icon("plus", size: 18) }
            .buttonStyle(IconButtonStyle(size: 30, lit: showAddMenu))
            .help("Ajouter")
            .popover(isPresented: $showAddMenu, arrowEdge: .trailing) {
                VStack(spacing: 2) {
                    MenuRow(icon: "layers", title: "Ajouter une collection TikTok", hint: "⌘N") {
                        showAddMenu = false; state.showAddCollection = true
                    }
                    MenuRow(icon: "list-plus", title: "Nouvelle playlist", hint: "⇧⌘N") {
                        showAddMenu = false; state.showNewPlaylist = true
                    }
                }
                .padding(6)
                .frame(width: 320)
                .presentationBackground(Theme.card)
            }
    }

    private func expanded(_ search: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            filters.padding(.top, 14)
            searchField(search).padding(.top, 12)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if filter == .all {
                        ForEach([ListInfo.liked(tracks), ListInfo.all(tracks), ListInfo.recent(tracks)], id: \.route) { row($0) }
                    }
                    if filter != .playlists {
                        ForEach(collections) { c in
                            row(.collection(c, tracks), kind: "Collection")
                                .appContextMenu {
                                    var e: [MenuEntry] = [.action("Synchroniser avec TikTok", icon: "refresh-cw") { Task { await library.sync(c) } }]
                                    if let url = URL(string: c.sourceURL) { e.append(.link("Ouvrir dans TikTok", icon: "external-link", url: url)) }
                                    e += [.divider, .action("Supprimer la collection…", icon: "trash-2", destructive: true) { deletingCollection = c }]
                                    return e
                                }
                        }
                    }
                    if filter != .collections {
                        ForEach(playlists) { p in
                            row(.playlist(p, tracks), kind: "Playlist")
                                // Drop sounds from a list onto a playlist to add them.
                                .dropDestination(for: String.self) { ids, _ in
                                    let byID = Dictionary(tracks.map { ($0.videoID, $0) }, uniquingKeysWith: { a, _ in a })
                                    for id in ids { if let t = byID[id] { library.add(t, to: p) } }
                                    return !ids.isEmpty
                                }
                                .appContextMenu {
                                    [.action("Renommer…", icon: "pencil") { newName = p.name; renaming = p },
                                     .divider,
                                     .action("Supprimer la playlist…", icon: "trash-2", destructive: true) { deletingPlaylist = p }]
                                }
                        }
                    }
                    if collections.isEmpty && filter != .playlists {
                        emptyHint("Ajoute ta première collection TikTok", action: "Ajouter une collection") { state.showAddCollection = true }
                    } else if playlists.isEmpty && filter == .playlists {
                        emptyHint("Crée une playlist pour mélanger tes sons", action: "Nouvelle playlist") { state.showNewPlaylist = true }
                    }
                }
                .padding(.vertical, 8)
            }
            .scrollIndicators(.never)
            .padding(.horizontal, -8)

            footer
        }
        .padding(.horizontal, 16)
        .padding(.top, 38)   // room for the window buttons
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity)
        .background(Theme.card, in: .rect(cornerRadius: 10, style: .continuous))
        // The window must not open with the cursor in the search field: the space bar is play / pause.
        .onAppear {
            DispatchQueue.main.async {
                searchFocused = false
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
        }
        .alert("Renommer la playlist", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Nom", text: $newName)
            Button("Annuler", role: .cancel) {}
            Button("Renommer") { if let p = renaming { library.rename(p, to: newName) } }
        }
        .confirmationDialog("Supprimer la collection « \(deletingCollection?.title ?? "") » ?",
                            isPresented: Binding(get: { deletingCollection != nil }, set: { if !$0 { deletingCollection = nil } })) {
            Button("Supprimer", role: .destructive) {
                guard let c = deletingCollection else { return }
                player.forget(ids: Set(c.trackIDs))
                if state.opened == .collection(c.sourceURL) { state.showPlayer() }
                library.delete(c)
            }
        } message: { Text("Les sons qui ne sont dans aucune autre liste sont supprimés du Mac.") }
        .confirmationDialog("Supprimer la playlist « \(deletingPlaylist?.name ?? "") » ?",
                            isPresented: Binding(get: { deletingPlaylist != nil }, set: { if !$0 { deletingPlaylist = nil } })) {
            Button("Supprimer", role: .destructive) {
                guard let p = deletingPlaylist else { return }
                if state.opened == .playlist(p.createdAt.timeIntervalSinceReferenceDate) { state.showPlayer() }
                library.delete(p)
            }
        } message: { Text("Les sons restent dans ta bibliothèque.") }
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 10) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    Icon("library", size: 20)
                    Text("Ta bibliothèque").font(.headline).lineLimit(1)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Replier la bibliothèque")
            Spacer()
            addMenu
        }
        .foregroundStyle(.white)
    }

    /// The filter chips on one line each; on a narrow library they tighten up, then scroll sideways rather than wrap.
    private var filters: some View {
        ViewThatFits(in: .horizontal) {
            chips(spacing: 8, padding: 12)
            chips(spacing: 6, padding: 9)
            ScrollView(.horizontal) { chips(spacing: 6, padding: 10) }
                .scrollIndicators(.never)
        }
    }

    private func chips(spacing: CGFloat, padding: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(Filter.allCases, id: \.self) { f in
                Button { withAnimation(.easeOut(duration: 0.15)) { filter = f } } label: {
                    Text(f.rawValue)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, padding).padding(.vertical, 6)
                        .foregroundStyle(filter == f ? Theme.accentInk : .white)
                        .background(filter == f ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.row), in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func searchField(_ text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Icon("search", size: 14).foregroundStyle(Theme.textSecondary)
            TextField("Rechercher un son", text: text)
                .textFieldStyle(.plain)
                .focused($searchFocused)
            if !text.wrappedValue.isEmpty {
                Button { text.wrappedValue = "" } label: { Icon("x", size: 13) }
                    .buttonStyle(.plain).foregroundStyle(Theme.textSecondary)
                    .help("Effacer")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(Theme.row, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(searchFocused ? Theme.accent.opacity(0.7) : .clear, lineWidth: 1.5))
        .background {
            // ⌘F focuses the search field.
            Button("") { searchFocused = true }.keyboardShortcut("f").hidden()
        }
    }

    private func row(_ info: ListInfo, kind: String? = nil) -> some View {
        LibraryRow(info: info, kind: kind, selected: isOpen(info), playing: isPlaying(info), isPlaying: player.isPlaying) {
            open(info)
        }
    }

    private func emptyHint(_ text: String, action: String, perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text).font(.callout.weight(.semibold))
            Button(action, action: perform).buttonStyle(PillButtonStyle(prominent: true))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.row, in: .rect(cornerRadius: 8))
        .padding(.horizontal, 8).padding(.top, 10)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            DownloadStatus()
            Spacer(minLength: 0)
            Button { state.showQueue.toggle() } label: { Icon("list-music", size: 17) }
                .buttonStyle(IconButtonStyle(size: 30, lit: state.showQueue))
                .help("File d'attente (⌥⌘U)")
            Button { state.showSettings.toggle() } label: { Icon("settings", size: 17) }
                .buttonStyle(IconButtonStyle(size: 30, lit: state.showSettings))
                .help("Réglages (⌘,)")
        }
        .padding(.top, 8)
    }
}

private struct LibraryRow: View {
    let info: ListInfo
    let kind: String?
    let selected: Bool
    let playing: Bool
    let isPlaying: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ListArt(info: info, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.title).font(.body.weight(.medium)).lineLimit(1)
                        .foregroundStyle(playing ? Theme.accent : .white)
                    Text([kind, info.subtitle].compactMap { $0 }.joined(separator: " · "))
                        .font(.callout).foregroundStyle(Theme.textSecondary).lineLimit(1).monospacedDigit()
                }
                Spacer(minLength: 4)
                if playing {
                    Group {
                        if isPlaying { PlayingBars(size: 14) } else { Icon("volume-2", size: 15) }
                    }
                    .foregroundStyle(Theme.accent)
                }
            }
            .padding(8)
            .background(selected ? Color.white.opacity(0.12) : (hover ? Color.white.opacity(0.06) : .clear),
                        in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .padding(.horizontal, 8)
    }
}

/// What Spooky is reading / downloading, at the foot of the library.
private struct DownloadStatus: View {
    @Environment(LibraryManager.self) private var library
    @Environment(AppState.self) private var state

    var body: some View {
        if state.importing > 0 || library.isDownloading || library.isAutoSyncing {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.caption.weight(.semibold)).monospacedDigit().lineLimit(1)
                    if library.isDownloading, let t = library.currentTitle {
                        Text(t).font(.caption2).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    }
                }
            }
            .transition(.opacity)
        }
    }

    private var title: String {
        if state.importing > 0 { return "Spooky lit la collection…" }
        if library.isDownloading { return "Téléchargement \(library.doneInRun + 1) sur \(library.totalInRun)" }
        return "Synchronisation…"
    }
}

import SwiftData
import SwiftUI

/// The sounds of a list, Spotify-style: numbered rows (the number turns into play on hover), small artwork,
/// title over artist, creator, date added and duration; a column header that sticks while scrolling.
/// Click selects, double-click plays, right-click (or •••) for actions, drag a row onto a playlist on the shelf.
struct SoundList: View {
    let tracks: [Track]
    let playContext: String?
    var removeLabel: String? = nil
    var onRemove: (([Track]) -> Void)? = nil
    /// Fill of the column header once it sticks to the top (the list's colour, darkened).
    var pinnedFill: Color = Theme.card

    @Environment(LibraryManager.self) private var library
    @Environment(AudioPlayer.self) private var player
    @Query(sort: \Playlist.updatedAt, order: .reverse) private var playlists: [Playlist]
    @State private var selected: String?
    @State private var sort: SortKey?
    @State private var ascending = true
    @State private var renaming: Track?
    @State private var newName = ""
    @State private var deleting: Track?
    @State private var newPlaylistFor: Track?
    @State private var playlistName = ""
    @State private var width: CGFloat = 1000
    @State private var headerPinned = false

    enum SortKey { case title, creator, added, duration }

    private var rows: [Track] {
        guard let sort else { return tracks }
        let sorted: [Track]
        switch sort {
        case .title: sorted = tracks.sorted { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
        case .creator: sorted = tracks.sorted { $0.uploader.localizedCaseInsensitiveCompare($1.uploader) == .orderedAscending }
        case .added: sorted = tracks.sorted { $0.addedAt < $1.addedAt }
        case .duration: sorted = tracks.sorted { $0.duration < $1.duration }
        }
        return ascending ? sorted : sorted.reversed()
    }

    var body: some View {
        let rows = rows
        let layout = Columns(width: width)
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                Section {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, t in
                        SoundRow(number: i + 1, track: t, layout: layout,
                                 isCurrent: player.current?.id == t.videoID, isPlaying: player.isPlaying,
                                 isSelected: selected == t.videoID,
                                 select: { selected = t.videoID },
                                 play: { play(t, in: rows) },
                                 like: { library.toggleFavorite(t) },
                                 menu: { AnyView(Deferred { menu(t, in: rows) }) })
                        .draggable(t.videoID) {
                            HStack(spacing: 8) {
                                ArtworkView(url: t.artworkURL, size: 32, corner: 4)
                                Text(t.displayTitle).font(.callout.weight(.semibold))
                            }
                            .padding(6).background(Theme.row, in: .rect(cornerRadius: 8))
                        }
                        .contextMenu { Deferred { menu(t, in: rows) } }
                    }
                } header: {
                    header(layout)
                }
            }
        .padding(.horizontal, 16)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .alert("Renommer le son", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Titre", text: $newName)
            Button("Annuler", role: .cancel) {}
            Button("Renommer") { if let t = renaming { library.rename(t, to: newName) } }
        }
        .alert("Nouvelle playlist", isPresented: Binding(get: { newPlaylistFor != nil }, set: { if !$0 { newPlaylistFor = nil } })) {
            TextField("Nom", text: $playlistName)
            Button("Annuler", role: .cancel) {}
            Button("Créer") { if let t = newPlaylistFor { library.createPlaylist(named: playlistName, with: [t.videoID]) } }
        }
        .confirmationDialog("Supprimer « \(deleting?.displayTitle ?? "") » du Mac ?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Supprimer", role: .destructive) {
                guard let t = deleting else { return }
                player.forget(ids: [t.videoID])
                library.deleteTrack(t)
            }
        } message: { Text("Le son est supprimé du Mac et de toutes les listes.") }
    }

    // MARK: Header

    private func header(_ layout: Columns) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Columns.gap) {
                Text("#").frame(width: Columns.number, alignment: .trailing)
                sortButton("Titre", .title).frame(maxWidth: .infinity, alignment: .leading)
                if layout.showsCreator { sortButton("Créateur", .creator).frame(width: layout.creator, alignment: .leading) }
                if layout.showsAdded { sortButton("Date d'ajout", .added).frame(width: Columns.added, alignment: .leading) }
                Color.clear.frame(width: Columns.like)
                sortButton(nil, .duration).frame(width: Columns.duration, alignment: .trailing)
                Color.clear.frame(width: Columns.more)
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 16)
            .frame(height: 36)
            Rectangle().fill(.white.opacity(0.1)).frame(height: 1).padding(.horizontal, 16)
        }
        // Transparent over the header gradient. Once it sticks over the rows it takes the panel's own top colour,
        // edge to edge, and fades out below instead of ending on a hard line: no box on top of the list.
        .background {
            if headerPinned {
                VStack(spacing: 0) {
                    pinnedFill
                    LinearGradient(colors: [pinnedFill, pinnedFill.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 18)
                        .padding(.bottom, -18)
                }
                .padding(.horizontal, -16)
                .transition(.opacity)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY <= 0.5 } action: { headerPinned = $0 }
        .animation(.easeOut(duration: 0.15), value: headerPinned)
        .padding(.bottom, 8)
    }

    /// A column title that sorts on click: ascending, descending, back to the list's own order.
    private func sortButton(_ title: String?, _ key: SortKey) -> some View {
        Button {
            if sort != key { sort = key; ascending = true }
            else if ascending { ascending = false }
            else { sort = nil }
        } label: {
            HStack(spacing: 4) {
                if let title { Text(title) } else { Icon("clock", size: 15) }
                if sort == key {
                    Icon(ascending ? "chevron-up" : "chevron-down", size: 12)
                        .foregroundStyle(Theme.accent)
                }
            }
            .foregroundStyle(sort == key ? .white : Theme.textSecondary)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(title.map { "Trier par \($0.lowercased())" } ?? "Trier par durée")
    }

    // MARK: Actions

    private func play(_ track: Track, in rows: [Track]) {
        selected = track.videoID
        let playable = rows.compactMap(\.playable)
        guard let p = track.playable, let i = playable.firstIndex(of: p) else {
            if track.status == .failed { library.retry(track) }
            return
        }
        if player.current?.id == p.id { player.togglePlay(); return }
        // A re-sorted list is a one-off order: don't let it overwrite the list's remembered modes.
        player.play(playable, startAt: i, context: sort == nil ? playContext : nil)
    }

    @ViewBuilder
    private func menu(_ t: Track, in rows: [Track]) -> some View {
        if let p = t.playable {
            Button("Lire") { play(t, in: rows) }
            Button("Lire ensuite") { player.playNext(p) }
            Button("Ajouter à la file d'attente") { player.addToQueue(p) }
            Divider()
        }
        Menu("Ajouter à une playlist") {
            Button("Nouvelle playlist…") { playlistName = ""; newPlaylistFor = t }
            if !playlists.isEmpty { Divider() }
            ForEach(playlists) { pl in
                Button(pl.name) { library.add(t, to: pl) }
            }
        }
        Button(t.isFavorite ? "Retirer des titres likés" : "Ajouter aux titres likés") { library.toggleFavorite(t) }
        Divider()
        Button("Renommer…") { newName = t.displayTitle; renaming = t }
        if let url = URL(string: t.sourceURL) { Link("Voir sur TikTok", destination: url) }
        if let file = t.fileURL, t.status == .done {
            Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            Button("Retélécharger le son") { library.redownload(t) }
        }
        if t.status == .failed { Button("Réessayer") { library.retry(t) } }
        Divider()
        if let onRemove, let removeLabel { Button(removeLabel) { onRemove([t]) } }
        Button("Supprimer du Mac…", role: .destructive) { deleting = t }
    }
}

/// Column widths; the creator and date columns drop out on narrow windows, like Spotify's.
struct Columns {
    static let gap: CGFloat = 16
    static let number: CGFloat = 28
    static let added: CGFloat = 130
    static let like: CGFloat = 24
    static let duration: CGFloat = 48
    static let more: CGFloat = 24

    let width: CGFloat
    var showsCreator: Bool { width > 760 }
    var showsAdded: Bool { width > 980 }
    var creator: CGFloat { min(max(width * 0.22, 140), 260) }
}

private struct SoundRow: View {
    static let height: CGFloat = 56

    let number: Int
    let track: Track
    let layout: Columns
    let isCurrent: Bool
    let isPlaying: Bool
    let isSelected: Bool
    let select: () -> Void
    let play: () -> Void
    let like: () -> Void
    let menu: () -> AnyView
    @State private var hover = false

    var body: some View {
        HStack(spacing: Columns.gap) {
            leading.frame(width: Columns.number, alignment: .trailing)

            HStack(spacing: 12) {
                ArtworkView(url: track.artworkURL, size: 40, corner: 4)
                    .opacity(track.status == .done ? 1 : 0.5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.displayTitle)
                        .font(.body.weight(.medium))
                        .foregroundStyle(isCurrent ? Theme.accent : (track.status == .done ? .white : .white.opacity(0.55)))
                        .lineLimit(1)
                    Text(secondLine)
                        .font(.callout)
                        .foregroundStyle(track.status == .failed ? Theme.failed : Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if layout.showsCreator {
                Text(track.uploader.isEmpty ? "" : "@\(track.uploader)")
                    .font(.callout).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    .frame(width: layout.creator, alignment: .leading)
            }
            if layout.showsAdded {
                Text(addedText).font(.callout).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    .frame(width: Columns.added, alignment: .leading)
            }

            // A ZStack keeps its width when empty (a Group with no child would collapse to zero).
            ZStack {
                if track.isFavorite || hover {
                    Button(action: like) {
                        Icon("heart", size: 16, filled: track.isFavorite)
                            .foregroundStyle(track.isFavorite ? Theme.accent : Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: Columns.like)

            trailing.frame(width: Columns.duration, alignment: .trailing)

            // A Menu is a real AppKit pop-up button: create it only on the hovered row, not on all 59.
            ZStack {
                if hover {
                    Menu { menu() } label: {
                        Icon("ellipsis", size: 18).foregroundStyle(.white)
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                }
            }
            .frame(width: Columns.more)
        }
        .padding(.horizontal, 16)
        .frame(height: Self.height)
        .background(rowBackground, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onTapGesture(count: 2, perform: play)
        .simultaneousGesture(TapGesture().onEnded(select))
        .onHover { hover = $0 }
    }

    private var rowBackground: Color {
        if isSelected { return .white.opacity(0.14) }
        return hover ? .white.opacity(0.07) : .clear
    }

    /// The number; on hover a play button; the playing sound shows an animated wave.
    @ViewBuilder
    private var leading: some View {
        if hover, track.status == .done {
            Button(action: play) {
                Icon(isCurrent && isPlaying ? "pause" : "play", size: 14, filled: true).foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .help(isCurrent && isPlaying ? "Pause" : "Lire")
        } else if isCurrent && isPlaying {
            PlayingBars(size: 14).foregroundStyle(Theme.accent)
        } else {
            Text("\(number)").font(.body.monospacedDigit())
                .foregroundStyle(isCurrent ? Theme.accent : Theme.textSecondary)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch track.status {
        case .done:
            Text(formatTime(track.duration)).font(.callout.monospacedDigit()).foregroundStyle(Theme.textSecondary)
        case .downloading:
            ProgressView().controlSize(.small)
        case .pending:
            Icon("circle-arrow-down", size: 16).foregroundStyle(Theme.textSecondary)
        case .failed:
            Icon("circle-alert", size: 16).foregroundStyle(Theme.failed)
        }
    }

    private var secondLine: String {
        switch track.status {
        case .failed: track.errorMessage ?? "Échec du téléchargement"
        case .pending: "En attente…"
        case .downloading: "Téléchargement…"
        case .done: track.artist
        }
    }

    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateTimeStyle = .named
        return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.setLocalizedDateFormatFromTemplate("d MMM y")
        return f
    }()

    private var addedText: String {
        if track.addedAt > Date(timeIntervalSinceNow: -30 * 86400) { return Self.relative.localizedString(for: track.addedAt, relativeTo: .now) }
        return Self.day.string(from: track.addedAt)
    }
}

/// Builds its content only when SwiftUI actually renders it (a menu being opened),
/// not every time the row it is attached to is laid out.
private struct Deferred<Content: View>: View {
    let content: () -> Content
    init(@ViewBuilder _ content: @escaping () -> Content) { self.content = content }
    var body: some View { content() }
}

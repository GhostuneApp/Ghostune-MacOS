import SwiftData
import SwiftUI

// MARK: - Edit a list (title, cover, order)

struct EditListSheet: View {
    let kind: String
    let initialTitle: String
    let coverURL: URL?
    let onSave: (String, CoverChange, [String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var items: [Track]
    @State private var cover: CoverChange = .keep
    @State private var preview: NSImage?
    @State private var importing = false

    init(kind: String, initialTitle: String, coverURL: URL?, tracks: [Track], onSave: @escaping (String, CoverChange, [String]) -> Void) {
        self.kind = kind
        self.initialTitle = initialTitle
        self.coverURL = coverURL
        self.onSave = onSave
        _title = State(initialValue: initialTitle)
        _items = State(initialValue: tracks)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 8) {
                    Group {
                        if let preview {
                            Image(nsImage: preview).resizable().scaledToFill()
                        } else if case .remove = cover {
                            CollectionCover(urls: items.map(\.artworkURL), size: 120)
                        } else {
                            ListCover(cover: coverURL, urls: items.map(\.artworkURL), size: 120)
                        }
                    }
                    .frame(width: 120, height: 120)
                    .clipShape(.rect(cornerRadius: 8))
                    HStack {
                        Button("Choisir…") { importing = true }
                        if preview != nil || (coverURL != nil && !isRemoved) {
                            Button("Retirer") { preview = nil; cover = .remove }
                        }
                    }
                    .controlSize(.small)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Modifier \(kind)").font(.title2.bold())
                    TextField("Titre", text: $title).textFieldStyle(.roundedBorder).font(.title3)
                    Text("Fais glisser les sons pour changer l'ordre. Les sons retirés d'une collection ne reviennent pas à la synchro.")
                        .font(.caption).foregroundStyle(.secondary)
                    Menu("Trier…") {
                        Button("Titre (A-Z)") { sort { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending } }
                        Button("Artiste (A-Z)") { sort { $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending } }
                        Button("Ajouts récents") { sort { $0.addedAt > $1.addedAt } }
                        Button("Les plus écoutés") { sort { $0.playCount > $1.playCount } }
                    }
                    .fixedSize()
                }
            }
            .padding(20)

            List {
                ForEach(items) { t in
                    HStack(spacing: 10) {
                        Icon("grip-vertical", size: 14).foregroundStyle(.tertiary)
                        ArtworkView(url: t.artworkURL, size: 28, corner: 4)
                        Text(t.displayTitle).lineLimit(1)
                        Spacer()
                        Button { items.removeAll { $0.id == t.id } } label: { Icon("circle-x", size: 16) }
                            .buttonStyle(.borderless).foregroundStyle(Theme.failed).help("Retirer")
                    }
                }
                .onMove { items.move(fromOffsets: $0, toOffset: $1) }
            }
            .frame(minHeight: 300)

            HStack {
                Spacer()
                Button("Annuler", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Enregistrer") {
                    onSave(title, cover, items.map(\.videoID))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 620)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let img = NSImage(contentsOf: url) { preview = img; cover = .set(img) }
        }
    }

    private var isRemoved: Bool { if case .remove = cover { true } else { false } }

    private func sort(by areInOrder: (Track, Track) -> Bool) {
        withAnimation { items.sort(by: areInOrder) }
    }
}

/// ⌘⇧N: name a new, empty playlist.
struct NewPlaylistSheet: View {
    @Environment(LibraryManager.self) private var library
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Nouvelle playlist").font(.title2.bold())
            TextField("", text: $name, prompt: Text("Nom de la playlist").foregroundStyle(Theme.textSecondary))
                .focused($focused)
                .themedField(focused: focused)
                .onSubmit(create)
            HStack {
                Spacer()
                Button("Annuler", role: .cancel) { dismiss() }
                    .buttonStyle(QuietPillStyle()).keyboardShortcut(.cancelAction)
                Button("Créer", action: create)
                    .buttonStyle(PillButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 380)
        .presentationBackground(Theme.card)
        .onAppear { focused = true }
    }

    private func create() {
        let p = library.createPlaylist(named: name)
        state.open(.playlist(p.createdAt.timeIntervalSinceReferenceDate))
        dismiss()
    }
}

import SwiftData
import SwiftUI

@main
struct GhostuneApp: App {
    let container: ModelContainer
    @State private var library: LibraryManager
    @State private var player = AudioPlayer()
    @State private var state = AppState()

    init() {
        // An explicit store inside Ghostune's folder: the app isn't sandboxed, so the default
        // location (~/Library/Application Support/default.store) would be shared with other apps.
        let config = ModelConfiguration(url: Storage.root.appendingPathComponent("Library.store"))
        let container = try! ModelContainer(for: Track.self, TTCollection.self, Playlist.self, configurations: config)
        self.container = container
        _library = State(initialValue: LibraryManager(context: container.mainContext))
    }

    var body: some Scene {
        Window("Ghostune", id: "main") {
            RootView()
                .environment(library)
                .environment(player)
                .environment(state)
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
                .frame(minWidth: 860, minHeight: 560)
                .onAppear {
                    let lib = library
                    player.onTrackStarted = { id in lib.recordPlay(id) }
                    // Picks up where you left off (paused), like Spotify.
                    player.restoreState { lib.findTrack($0)?.playable }
                    KeyboardShortcuts.install(player: player)
                }
        }
        .modelContainer(container)
        .defaultSize(width: 1180, height: 760)
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .commands { GhostuneCommands(player: player, library: library, state: state) }

        Settings {
            SettingsView()
                .environment(library)
                .environment(player)
                .environment(state)
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
        }
        .modelContainer(container)

    }
}

/// What the window shows: the selected page, and the panels / overlays that are open.
@MainActor
@Observable
final class AppState {
    /// The list open on the stage; nil = the stage shows what is playing.
    /// `-ui.opened <context key>` at launch opens that list (used to capture screens; never saved).
    private(set) var opened: ListRoute? = ListRoute(contextKey: UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["ui.opened"] as? String)
    var showAddCollection = false
    var showNewPlaylist = false
    var showQueue = false
    var showEqualizer = false
    var searchText = ""
    /// Links being read right now (shared from Safari, ghostune:// links…).
    var importing = 0

    /// Opens a list on the stage (the shelf cover lifts into the stage header).
    func open(_ route: ListRoute?) {
        withAnimation(.spring(duration: 0.5, bounce: 0.18)) {
            searchText = ""
            opened = route
        }
    }

    /// Back to the sound playing now.
    func showPlayer() { open(nil) }

    /// Imports a TikTok link and opens the collection once it has been read.
    func importLink(_ link: String, library: LibraryManager) {
        importing += 1
        Task {
            defer { importing -= 1 }
            do {
                let c = try await library.addCollection(link: link)
                open(.collection(c.sourceURL))
            } catch {
                library.lastError = error.localizedDescription
            }
        }
    }
}

enum Theme {
    /// Spooky lavender: the one tint for everything interactive (play, active filter, current sound, active options).
    static let accent = Color(red: 0.702, green: 0.545, blue: 1.0)          // #B38BFF
    /// Dark violet ink used on top of the accent (play glyph on the violet button, active chip text).
    static let accentInk = Color(red: 0.102, green: 0.063, blue: 0.188)     // #1A1030
    /// Blue-violet partner used in gradients.
    static let secondary = Color(red: 0.45, green: 0.45, blue: 0.98)
    /// Night navy of the logo background.
    static let night = Color(red: 0.08, green: 0.01, blue: 0.17)
    static let gradient = LinearGradient(colors: [secondary, accent], startPoint: .topLeading, endPoint: .bottomTrailing)
    /// App background: charcoal tinted with Spooky's night violet (never pure black).
    static let background = Color(red: 0.047, green: 0.039, blue: 0.071)   // #0C0A12
    /// Raised surfaces (tiles, banners): one step above the background.
    static let card = Color(red: 0.090, green: 0.078, blue: 0.122)         // #17141F
    /// Second step: chips, symbol covers, rows.
    static let row = Color(red: 0.133, green: 0.118, blue: 0.173)          // #221E2C
    /// Text on the violet ground, a step down from white.
    static let textSecondary = Color(red: 0.647, green: 0.624, blue: 0.706) // #A59FB4
    static let failed = Color(red: 1.0, green: 0.48, blue: 0.52)            // #FF7A85
}

extension View {
    /// Charcoal background for a whole page (lists and scroll views included).
    func themedBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.background)
    }
}

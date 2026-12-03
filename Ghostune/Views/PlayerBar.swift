import SwiftData
import SwiftUI

/// Spotify-like player across the bottom of the window: the sound and its like on the left,
/// transport and progress in the middle, speed / EQ / queue / volume on the right.
struct PlayerBar: View {
    @Environment(AudioPlayer.self) private var player
    @Environment(LibraryManager.self) private var library
    @Environment(AppState.self) private var state
    @State private var entry: (id: String, track: Track)?
    @State private var showEQ = false

    private var model: Track? { entry?.id == player.current?.id ? entry?.track : nil }
    /// The big player is on screen (nothing opened on the stage).
    private var stageShowsPlayer: Bool { state.opened == nil && state.searchText.isEmpty }

    var body: some View {
        HStack(spacing: 16) {
            nowPlaying
                .frame(minWidth: 200, maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 6) {
                TransportControls(compact: false)
                ProgressSlider()
            }
            .frame(minWidth: 340, idealWidth: 560, maxWidth: 620)
            .disabled(player.current == nil)

            tools
                .frame(minWidth: 200, maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(height: 80)
        .onChange(of: player.current?.id, initial: true) { _, id in
            entry = id.flatMap { id in library.findTrack(id).map { (id, $0) } }
        }
    }

    @ViewBuilder
    private var nowPlaying: some View {
        if let track = player.current {
            HStack(spacing: 12) {
                Button { stageShowsPlayer ? state.open(ListRoute(contextKey: player.contextKey)) : state.showPlayer() } label: {
                    ArtworkView(url: track.artworkURL, size: 56, corner: 6)
                }
                .buttonStyle(.plain)
                .help(stageShowsPlayer ? "Ouvrir la liste en cours" : "Afficher le lecteur (⌘L)")
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(track.artist).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
                if let model {
                    Button { library.toggleFavorite(model) } label: { Icon("heart", size: 16, filled: model.isFavorite) }
                        .buttonStyle(IconButtonStyle(size: 30, lit: model.isFavorite))
                        .help(model.isFavorite ? "Retirer des titres likés" : "Ajouter aux titres likés")
                }
            }
        } else {
            HStack(spacing: 10) {
                Image("Spooky").resizable().frame(width: 40, height: 40).clipShape(.rect(cornerRadius: 10, style: .continuous))
                Text("Rien en lecture").font(.callout).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private var tools: some View {
        HStack(spacing: 2) {
            Button { stageShowsPlayer ? state.open(ListRoute(contextKey: player.contextKey) ?? .all) : state.showPlayer() } label: {
                Icon("maximize-2", size: 16)
            }
            .buttonStyle(IconButtonStyle(size: 32, lit: stageShowsPlayer && player.current != nil))
            .help("Lecteur en grand (⌘L)")
            .disabled(player.current == nil)
            SpeedMenu()
            Button { showEQ.toggle() } label: { Icon("sliders-vertical", size: 17) }
                .buttonStyle(IconButtonStyle(size: 32, lit: player.equalizer.enabled))
                .help("Égaliseur")
                .popover(isPresented: $showEQ, arrowEdge: .top) { EqualizerPanel().frame(width: 460).padding(18) }
            if player.sleepAt != nil || player.sleepAtTrackEnd {
                SleepMenu()
                    .labelStyle(.iconOnly)
                    .menuStyle(.button).menuIndicator(.hidden)
                    .buttonStyle(IconButtonStyle(size: 32, lit: true))
                    .fixedSize()
            }
            Button { state.showQueue.toggle() } label: { Icon("list-music", size: 17) }
                .buttonStyle(IconButtonStyle(size: 32, lit: state.showQueue))
                .help("File d'attente (⌥⌘U)")
            VolumeControl().frame(width: 120)
        }
    }
}

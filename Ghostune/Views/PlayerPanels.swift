import SwiftUI

/// "File d'attente": a panel on the right, same look as the library on the left (a raised card with rows).
/// Drag to reorder, double-click to jump, ⌫ or the × to remove.
struct QueueView: View {
    @Environment(AudioPlayer.self) private var player
    @Environment(AppState.self) private var state
    @State private var selection = Set<Int>()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let cur = player.current { nowPlaying(cur).padding(.top, 14) }
            upNextHeader.padding(.top, 18)
            list
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.card, in: .rect(cornerRadius: 10, style: .continuous))
    }

    private var header: some View {
        HStack {
            Text("File d'attente").font(.title3.weight(.bold))
            Spacer(minLength: 0)
            Button { state.showQueue = false } label: { Icon("x", size: 15) }
                .buttonStyle(IconButtonStyle(size: 28))
                .help("Fermer la file d'attente")
        }
        .padding(.horizontal, 16)
    }

    private func nowPlaying(_ cur: PlayableTrack) -> some View {
        HStack(spacing: 12) {
            ArtworkView(url: cur.artworkURL, size: 44, corner: 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(cur.title).font(.body.weight(.medium)).foregroundStyle(Theme.accent).lineLimit(1)
                Text(cur.artist).font(.callout).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            PlayingBars(size: 14, animating: player.isPlaying).foregroundStyle(Theme.accent)
        }
        .padding(8)
        .background(Theme.accent.opacity(0.12), in: .rect(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 8)
    }

    private var upNextHeader: some View {
        HStack {
            Text("À suivre").font(.callout.weight(.semibold)).foregroundStyle(Theme.textSecondary)
            Spacer()
            if !player.upcoming.isEmpty {
                Text(sonsLabel(player.upcoming.count)).font(.callout).foregroundStyle(Theme.textSecondary).monospacedDigit()
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 6)
    }

    private var list: some View {
        List(selection: $selection) {
            if player.upcoming.isEmpty {
                Text(player.repeatMode == .all ? "La liste reprendra au début." : "Rien après ce titre.")
                    .font(.callout).foregroundStyle(Theme.textSecondary)
                    .listRowBackground(Color.clear).listRowSeparator(.hidden)
                    .selectionDisabled()
            }
            ForEach(Array(player.upcoming.enumerated()), id: \.offset) { offset, t in
                QueueRow(track: t, selected: selection.contains(offset)) { player.removeUpcoming(at: IndexSet(integer: offset)) }
                    .tag(offset)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 1, leading: 8, bottom: 1, trailing: 8))
                    .appContextMenu {
                        [.action("Lire maintenant", icon: "play") { player.jump(toUpcoming: offset) },
                         .action("Retirer de la file", icon: "circle-x") { player.removeUpcoming(at: IndexSet(integer: offset)) }]
                    }
            }
            .onMove { player.moveUpcoming(from: $0, to: $1); selection = [] }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.never)
        .contextMenu(forSelectionType: Int.self) { _ in } primaryAction: { offsets in
            if let o = offsets.min() { player.jump(toUpcoming: o); selection = [] }
        }
        .onDeleteCommand {
            player.removeUpcoming(at: IndexSet(selection))
            selection = []
        }
    }
}

private struct QueueRow: View {
    let track: PlayableTrack
    let selected: Bool
    let remove: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: track.artworkURL, size: 40, corner: 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title).font(.body.weight(.medium)).lineLimit(1)
                Text(track.artist).font(.callout).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if hover {
                Button(action: remove) { Icon("circle-x", size: 16) }
                    .buttonStyle(.plain).foregroundStyle(Theme.textSecondary).help("Retirer")
            } else {
                Text(formatTime(track.duration)).font(.callout.monospacedDigit()).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(8)
        .background(selected ? Color.white.opacity(0.12) : (hover ? Color.white.opacity(0.06) : .clear),
                    in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onHover { hover = $0 }
    }
}

/// ⌥⌘E: the equalizer in its own sheet.
struct EqualizerSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Égaliseur").font(.title2.bold())
            EqualizerPanel()
            HStack {
                Spacer()
                Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 520)
    }
}

/// On / off, presets, curve and the 10 bands.
struct EqualizerPanel: View {
    @Environment(AudioPlayer.self) private var player

    var body: some View {
        @Bindable var eq = player.equalizer
        VStack(spacing: 16) {
            HStack {
                Toggle("Égaliseur", isOn: $eq.enabled).toggleStyle(.switch).font(.headline)
                Spacer()
                Picker("Préréglage", selection: Binding(get: { eq.presetName }, set: { name in
                    if let p = Equalizer.presets.first(where: { $0.name == name }) { eq.select(p) }
                })) {
                    ForEach(Equalizer.presets) { Text($0.name).tag($0.name) }
                    if !Equalizer.presets.contains(where: { $0.name == eq.presetName }) {
                        Divider()
                        Text(eq.presetName).tag(eq.presetName)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }

            VStack(spacing: 10) {
                EQCurve(gains: eq.gains).frame(height: 60).opacity(eq.enabled ? 1 : 0.3)
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(0..<10, id: \.self) { i in
                        VStack(spacing: 6) {
                            Text(String(format: "%+.0f", eq.gains[i])).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            VerticalSlider(value: Binding(get: { eq.gains[i] }, set: { eq.set(band: i, gain: $0) }),
                                           range: Equalizer.range)
                                .frame(height: 160)
                            Text(Equalizer.labels[i]).font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .disabled(!eq.enabled)
                .opacity(eq.enabled ? 1 : 0.4)
            }
            .padding(14)
            .background(Theme.card, in: .rect(cornerRadius: 12))

            HStack {
                Text("Double-clic sur une bande pour la remettre à 0").font(.caption).foregroundStyle(.tertiary)
                Spacer()
                Button("Réinitialiser") { eq.select(Equalizer.presets[0]) }
            }
        }
    }
}

/// Thin vertical slider for EQ bands (drag, scroll wheel; double-click resets).
struct VerticalSlider: View {
    @Binding var value: Float
    let range: ClosedRange<Float>

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let frac = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            ZStack(alignment: .bottom) {
                Capsule().fill(.white.opacity(0.12)).frame(width: 4)
                Rectangle().fill(.white.opacity(0.25)).frame(width: 12, height: 1).offset(y: -h / 2)
                Circle().fill(.white).frame(width: 16, height: 16)
                    .shadow(radius: 2)
                    .offset(y: -frac * (h - 16))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let f = 1 - min(max((g.location.y - 8) / (h - 16), 0), 1)
                value = (range.lowerBound + Float(f) * (range.upperBound - range.lowerBound)).rounded()
            })
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = 0 })
        }
    }
}

struct EQCurve: View {
    let gains: [Float]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let pts = gains.enumerated().map { i, g in
                CGPoint(x: w * (CGFloat(i) + 0.5) / CGFloat(gains.count), y: h / 2 - CGFloat(g / 12) * (h / 2 - 4))
            }
            ZStack {
                Path { p in p.move(to: CGPoint(x: 0, y: h / 2)); p.addLine(to: CGPoint(x: w, y: h / 2)) }
                    .stroke(.white.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [4]))
                Path { p in
                    guard let first = pts.first else { return }
                    p.move(to: first)
                    for i in 1..<pts.count {
                        let a = pts[i - 1], b = pts[i]
                        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                        p.addQuadCurve(to: mid, control: a)
                        if i == pts.count - 1 { p.addQuadCurve(to: b, control: b) }
                    }
                }
                .stroke(Theme.gradient, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
        }
    }
}

// MARK: - Full-screen player

/// The video (or the cover) filling the whole screen, with the sound's name and the transport over it.
/// Opens the window in macOS full screen; closing it (×, Échap, or leaving full screen) brings the window back.
struct FullscreenPlayer: View {
    @Environment(AudioPlayer.self) private var player
    @Environment(LibraryManager.self) private var library
    @Environment(AppState.self) private var state
    @AppStorage(LibraryManager.backgroundKey) private var bgMode = "artwork"
    @State private var window: NSWindow?
    /// We put the window in full screen ourselves, so we take it back out on close.
    @State private var enteredFullScreen = false
    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var aspect: CGFloat = 9.0 / 16

    private var model: Track? { player.current.flatMap { library.findTrack($0.id) } }

    var body: some View {
        ZStack {
            Color.black
            if let track = player.current {
                if let video = model?.videoURL {
                    // The clip whole, as a lit card, floating in its own blurred light (no black bars).
                    let clock = { [player] in (player.livePosition, player.isPlaying, player.rate) }
                    GeometryReader { geo in
                        let w = min((geo.size.height - 64) * aspect, geo.size.width - 96)
                        ZStack {
                            LoopingVideo(url: video, clock: clock, style: .ambient)
                                .opacity(0.9)
                            Color.black.opacity(0.3)
                            LoopingVideo(url: video, clock: clock,
                                         onAspect: { a in withAnimation(.smooth(duration: 0.4)) { aspect = min(max(a, 0.5), 1.9) } })
                                .frame(width: w, height: w / aspect)
                                .clipShape(.rect(cornerRadius: 24, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .strokeBorder(.white.opacity(0.14), lineWidth: 1))
                                .shadow(color: .black.opacity(0.55), radius: 40, y: 20)
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                    }
                    .id(video)
                    .transition(.opacity)
                } else {
                    StageBackground(tint: track.artworkURL)
                    GeometryReader { geo in
                        let side = min(geo.size.width, geo.size.height) * 0.6
                        ArtworkView(url: track.artworkURL, size: side, corner: 12)
                            .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
                            .position(x: geo.size.width / 2, y: geo.size.height * 0.45)
                    }
                    .id(track.id)
                }
                overlay(track)
                    .opacity(controlsVisible ? 1 : 0)
                    .animation(.easeOut(duration: 0.25), value: controlsVisible)
            }
        }
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .onContinuousHover { phase in
            if case .active = phase { revealControls() }
        }
        .background(WindowReader { window = $0 })
        .onChange(of: window, initial: true) { _, w in enterFullScreen(w) }
        .onChange(of: player.current?.id, initial: true) { _, id in
            if let id, bgMode == "video" { library.prioritizeVideo(for: id) }
        }
        .onChange(of: player.current == nil) { _, none in if none { close() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            // Left full screen from the green button or the menu: close the player too.
            guard (note.object as? NSWindow) == window, enteredFullScreen else { return }
            enteredFullScreen = false
            state.showFullscreen = false
        }
        .onDisappear { hideTask?.cancel() }
    }

    private func overlay(_ track: PlayableTrack) -> some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button { close() } label: { Icon("x", size: 20) }
                    .buttonStyle(IconButtonStyle(size: 40))
                    .keyboardShortcut(.cancelAction)
                    .help("Quitter le plein écran (Échap)")
            }
            .padding(24)
            .background(LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom))
            Spacer()
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    Text(track.title).font(.system(size: 34, weight: .heavy)).lineLimit(2).multilineTextAlignment(.center)
                    Text(track.artist).font(.title3.weight(.medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
                ProgressSlider().frame(maxWidth: 720)
                TransportControls(compact: false, large: true)
            }
            .padding(.horizontal, 40)
            .padding(.top, 60)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
        }
    }

    /// Controls fade out after a few seconds without the mouse moving (like a video player).
    private func revealControls() {
        controlsVisible = true
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, player.isPlaying else { return }
            controlsVisible = false
        }
    }

    private func enterFullScreen(_ w: NSWindow?) {
        guard let w, !w.styleMask.contains(.fullScreen) else { revealControls(); return }
        enteredFullScreen = true
        w.toggleFullScreen(nil)
        revealControls()
    }

    private func close() {
        if enteredFullScreen, let window, window.styleMask.contains(.fullScreen) {
            enteredFullScreen = false
            window.toggleFullScreen(nil)
        }
        state.showFullscreen = false
    }
}

/// Hands the hosting NSWindow to SwiftUI once the view is in one.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    final class Probe: NSView {
        var onWindow: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let w = window
            DispatchQueue.main.async { [weak self] in self?.onWindow?(w) }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let v = Probe()
        v.onWindow = onWindow
        return v
    }

    func updateNSView(_ v: Probe, context: Context) { v.onWindow = onWindow }
}

import SwiftUI

/// Shuffle · previous · play / pause · next · repeat.
struct TransportControls: View {
    @Environment(AudioPlayer.self) private var player
    var compact: Bool
    var large = false

    var body: some View {
        HStack(spacing: large ? 28 : 14) {
            if !compact {
                Button { player.toggleShuffle() } label: { Icon("shuffle", size: large ? 22 : 16) }
                    .buttonStyle(IconButtonStyle(size: large ? 40 : 28, lit: player.shuffle))
                    .font(large ? .system(size: 20, weight: .semibold) : nil)
                    .help(player.shuffle ? "Aléatoire activé" : "Aléatoire")
            }
            Button { player.previous() } label: { Icon("skip-back", size: large ? 28 : 16, filled: true) }
                .buttonStyle(IconButtonStyle(size: large ? 44 : 28))
                .font(large ? .system(size: 28) : .body)
                .help("Précédent")
            Button { player.togglePlay() } label: {
                Icon(player.isPlaying ? "pause" : "play", size: large ? 28 : 14, filled: true)
                    .foregroundStyle(Theme.background)
                    .offset(x: player.isPlaying ? 0 : (large ? 2 : 1))
                    .frame(width: large ? 72 : 34, height: large ? 72 : 34)
                    .background(.white, in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .help(player.isPlaying ? "Pause (espace)" : "Lecture (espace)")
            Button { player.next() } label: { Icon("skip-forward", size: large ? 28 : 16, filled: true) }
                .buttonStyle(IconButtonStyle(size: large ? 44 : 28))
                .font(large ? .system(size: 28) : .body)
                .help("Suivant")
            if !compact {
                Button { player.cycleRepeat() } label: { Icon(player.repeatMode == .one ? "repeat-1" : "repeat", size: large ? 22 : 16) }
                    .buttonStyle(IconButtonStyle(size: large ? 40 : 28, lit: player.repeatMode != .off))
                    .font(large ? .system(size: 20, weight: .semibold) : nil)
                    .help(player.repeatMode == .off ? "Répéter" : (player.repeatMode == .all ? "Répéter tout" : "Répéter ce son"))
            }
        }
        .font(large ? .title2 : .system(size: 14, weight: .semibold))
    }
}

/// Elapsed · scrubber · remaining. Dragging previews the time and seeks on release.
struct ProgressSlider: View {
    @Environment(AudioPlayer.self) private var player
    var light = false
    @State private var scrub: Double?
    @State private var hover = false

    var body: some View {
        let duration = max(player.duration, 0.1)
        let position = scrub ?? player.currentTime
        HStack(spacing: 8) {
            Text(formatTime(position)).frame(width: 40, alignment: .trailing)
            GeometryReader { geo in
                let w = geo.size.width
                let frac = CGFloat(min(max(position / duration, 0), 1))
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                    Capsule().fill(hover || scrub != nil ? Theme.accent : .white).frame(width: w * frac)
                    Circle().fill(.white).frame(width: 12, height: 12)
                        .offset(x: w * frac - 6)
                        .opacity(hover || scrub != nil ? 1 : 0)
                }
                .frame(height: hover || scrub != nil ? 5 : 4)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in scrub = Double(min(max(g.location.x / w, 0), 1)) * duration }
                    .onEnded { _ in
                        if let s = scrub { player.seek(to: s) }
                        scrub = nil
                    })
                .onHover { hover = $0 }
            }
            .frame(height: 14)
            Text("\u{2212}" + formatTime(max(player.duration - position, 0))).frame(width: 44, alignment: .leading)
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(light ? .white.opacity(0.75) : Theme.textSecondary)
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

struct VolumeControl: View {
    @Environment(AudioPlayer.self) private var player

    var body: some View {
        HStack(spacing: 6) {
            Button { player.volume = player.volume > 0 ? 0 : 0.7 } label: {
                Icon(icon, size: 16).frame(width: 18)
            }
            .buttonStyle(IconButtonStyle(size: 22))
            .help(player.volume == 0 ? "Réactiver le son" : "Couper le son")
            Slider(value: Binding(get: { Double(player.volume) }, set: { player.volume = Float($0) }), in: 0...1)
                .controlSize(.mini)
                .tint(.white)
        }
    }

    private var icon: String {
        switch player.volume {
        case 0: "volume-x"
        case ..<0.34: "volume"
        case ..<0.67: "volume-1"
        default: "volume-2"
        }
    }
}

/// Speed, with the TikTok "slowed" / "sped up" effect (pitch follows the speed).
struct SpeedMenu: View {
    @Environment(AudioPlayer.self) private var player

    var body: some View {
        Menu {
            Picker("Vitesse", selection: Binding(get: { player.rate }, set: { player.setRate($0) })) {
                ForEach([Float(0.75), 0.85, 0.9, 1, 1.1, 1.2, 1.3, 1.5], id: \.self) { r in
                    Text(r == 1 ? "Normale" : speedLabel(r)).tag(r)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Toggle("Effet slowed / sped up", isOn: Binding(get: { player.pitchFollowsSpeed }, set: { player.setPitchFollowsSpeed($0) }))
            Divider()
            SleepMenu()
        } label: {
            if player.rate == 1 { Icon("gauge", size: 20) }
            else { Text(speedLabel(player.rate)).font(.caption.weight(.bold)).monospacedDigit() }
        }
        .menuStyle(.button)
        .buttonStyle(IconButtonStyle(size: 40, lit: player.rate != 1))
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Vitesse et minuteur")
    }
}

struct SleepMenu: View {
    @Environment(AudioPlayer.self) private var player

    var body: some View {
        Menu {
            if player.sleepAt != nil || player.sleepAtTrackEnd {
                Button("Désactiver le minuteur") { player.setSleepTimer(minutes: nil) }
                Divider()
            }
            ForEach([5, 15, 30, 45, 60, 90], id: \.self) { m in
                Button("\(m) minutes") { player.setSleepTimer(minutes: m) }
            }
            Button("Fin du titre") { player.setSleepAtTrackEnd() }
        } label: {
            IconLabel(player.sleepRemaining.map { "Minuteur · \(formatTime($0))" } ?? (player.sleepAtTrackEnd ? "Minuteur · fin du titre" : "Minuteur de sommeil"),
                  icon: "moon")
        }
    }
}

import SwiftUI

/// "À suivre" inspector: drag to reorder, double-click to jump, ⌫ or the × to remove.
struct QueueView: View {
    @Environment(AudioPlayer.self) private var player
    @State private var selection = Set<Int>()

    var body: some View {
        List(selection: $selection) {
            if let cur = player.current {
                Section("En cours de lecture") {
                    HStack(spacing: 10) {
                        ArtworkView(url: cur.artworkURL, size: 36, corner: 4)
                        VStack(alignment: .leading) {
                            Text(cur.title).foregroundStyle(Theme.accent).lineLimit(1)
                            Text(cur.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .selectionDisabled()
                }
            }
            Section {
                if player.upcoming.isEmpty {
                    Text(player.repeatMode == .all ? "La liste reprendra au début." : "Rien après ce titre.")
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
                ForEach(Array(player.upcoming.enumerated()), id: \.offset) { offset, t in
                    QueueRow(track: t) { player.removeUpcoming(at: IndexSet(integer: offset)) }
                        .tag(offset)
                        .contextMenu {
                            Button("Lire maintenant") { player.jump(toUpcoming: offset) }
                            Button("Retirer de la file") { player.removeUpcoming(at: IndexSet(integer: offset)) }
                        }
                }
                .onMove { player.moveUpcoming(from: $0, to: $1); selection = [] }
            } header: {
                HStack {
                    Text("À suivre")
                    Spacer()
                    if !player.upcoming.isEmpty { Text(sonsLabel(player.upcoming.count)).foregroundStyle(.secondary) }
                }
            }
        }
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
    let remove: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            ArtworkView(url: track.artworkURL, size: 36, corner: 4)
            VStack(alignment: .leading) {
                Text(track.title).lineLimit(1)
                Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if hover {
                Button(action: remove) { Icon("circle-x", size: 16) }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Retirer")
            } else {
                Text(formatTime(track.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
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

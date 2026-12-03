import AVFoundation
import Foundation

/// 10-band graphic equalizer applied to everything the player outputs.
@MainActor
@Observable
final class Equalizer {
    static let frequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let labels = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    static let range: ClosedRange<Float> = -12...12

    struct Preset: Identifiable, Hashable {
        let name: String
        let gains: [Float]
        var id: String { name }
    }

    static let presets: [Preset] = [
        Preset(name: "Normal", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        Preset(name: "Basses+", gains: [7, 6, 5, 3, 1, 0, 0, 0, 0, 0]),
        Preset(name: "Basses max", gains: [10, 9, 7, 4, 1, 0, -1, -1, 0, 0]),
        Preset(name: "Aigus+", gains: [0, 0, 0, 0, 0, 1, 3, 5, 6, 7]),
        Preset(name: "Voix", gains: [-2, -2, -1, 1, 4, 5, 4, 2, 0, -1]),
        Preset(name: "Pop", gains: [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2]),
        Preset(name: "Rock", gains: [5, 4, 2, -1, -2, -1, 2, 4, 5, 5]),
        Preset(name: "Hip-hop", gains: [6, 5, 2, 3, -1, -1, 1, 0, 2, 3]),
        Preset(name: "Électro", gains: [5, 4, 1, 0, -2, 2, 1, 2, 5, 6]),
        Preset(name: "Acoustique", gains: [4, 4, 3, 1, 2, 2, 3, 3, 3, 2]),
        Preset(name: "Soirée", gains: [6, 5, 0, 0, 0, 0, 0, 0, 5, 6]),
        Preset(name: "Nuit (doux)", gains: [-2, -1, 0, 0, 1, 1, 0, -2, -4, -6]),
    ]

    let unit: AVAudioUnitEQ

    var enabled: Bool { didSet { apply(); save() } }
    var gains: [Float] { didSet { apply(); save() } }
    var presetName: String { didSet { save() } }

    init() {
        unit = AVAudioUnitEQ(numberOfBands: Self.frequencies.count)
        let d = UserDefaults.standard
        enabled = d.object(forKey: "eq.enabled") as? Bool ?? false
        gains = (d.array(forKey: "eq.gains") as? [Float]).flatMap { $0.count == 10 ? $0 : nil } ?? Array(repeating: 0, count: 10)
        presetName = d.string(forKey: "eq.preset") ?? "Normal"

        for (i, band) in unit.bands.enumerated() {
            band.frequency = Self.frequencies[i]
            band.bandwidth = 1.0
            band.filterType = i == 0 ? .lowShelf : (i == Self.frequencies.count - 1 ? .highShelf : .parametric)
            band.bypass = false
        }
        apply()
    }

    func select(_ preset: Preset) {
        presetName = preset.name
        gains = preset.gains
        if !enabled { enabled = true }
    }

    func set(band: Int, gain: Float) {
        gains[band] = gain
        presetName = "Personnalisé"
    }

    private func apply() {
        for (i, band) in unit.bands.enumerated() {
            band.gain = enabled ? gains[i] : 0
        }
        // Lower the overall level a bit when boosting, to avoid distortion.
        let maxBoost = enabled ? max(0, gains.max() ?? 0) : 0
        unit.globalGain = -maxBoost * 0.6
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(enabled, forKey: "eq.enabled")
        d.set(gains, forKey: "eq.gains")
        d.set(presetName, forKey: "eq.preset")
    }
}

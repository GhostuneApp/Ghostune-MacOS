import AppKit
import SwiftUI

/// Menu bar commands: Fichier (add, sync), Lecture (transport, volume, panels).
struct GhostuneCommands: Commands {
    let player: AudioPlayer
    let library: LibraryManager
    let state: AppState

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Réglages…") { showMain(); state.showSettings.toggle() }
                .keyboardShortcut(",")
        }

        CommandGroup(replacing: .newItem) {
            Button("Ajouter une collection TikTok…") { showMain(); state.showAddCollection = true }
                .keyboardShortcut("n")
            Button("Nouvelle playlist…") { showMain(); state.showNewPlaylist = true }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button("Synchroniser les collections") { Task { await library.syncAll() } }
                .keyboardShortcut("r")
                .disabled(library.isAutoSyncing)
        }

        CommandMenu("Lecture") {
            Button(player.isPlaying ? "Pause" : "Lecture") { player.togglePlay() }
                .disabled(player.current == nil)
            Button("Suivant") { player.next() }
                .keyboardShortcut(.rightArrow)
                .disabled(player.current == nil)
            Button("Précédent") { player.previous() }
                .keyboardShortcut(.leftArrow)
                .disabled(player.current == nil)
            Divider()
            Button("Avancer de 10 secondes") { player.skip(by: 10) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(player.current == nil)
            Button("Reculer de 10 secondes") { player.skip(by: -10) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(player.current == nil)
            Divider()
            Toggle("Aléatoire", isOn: Binding(get: { player.shuffle }, set: { _ in player.toggleShuffle() }))
            Menu("Répéter") {
                Picker("Répéter", selection: Binding(get: { player.repeatMode }, set: { mode in
                    while player.repeatMode != mode { player.cycleRepeat() }
                })) {
                    Text("Désactivé").tag(RepeatMode.off)
                    Text("Tout").tag(RepeatMode.all)
                    Text("Un seul").tag(RepeatMode.one)
                }
                .pickerStyle(.inline)
            }
            Divider()
            Button("Augmenter le volume") { player.volume += 0.1 }
                .keyboardShortcut(.upArrow)
            Button("Baisser le volume") { player.volume -= 0.1 }
                .keyboardShortcut(.downArrow)
            Divider()
            Button("Revenir au son en cours") { showMain(); state.showPlayer() }
                .keyboardShortcut("l")
                .disabled(player.current == nil || state.opened == nil)
            Button("Lecteur plein écran") { showMain(); state.showFullscreen.toggle() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(player.current == nil)
            Button(state.showQueue ? "Masquer la file d'attente" : "Afficher la file d'attente") { showMain(); state.showQueue.toggle() }
                .keyboardShortcut("u", modifiers: [.command, .option])
            Button("Égaliseur…") { showMain(); state.showEqualizer = true }
                .keyboardShortcut("e", modifiers: [.command, .option])
        }
    }

    private func showMain() {
        NSApp.activate()
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeKeyAndOrderFront(nil)
    }
}

/// Space bar = play / pause anywhere in the window, except while typing in a text field.
@MainActor
enum KeyboardShortcuts {
    private static var monitor: Any?

    static func install(player: AudioPlayer) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak player] event in
            guard event.keyCode == 49,   // space
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  let player, player.current != nil,
                  !(NSApp.keyWindow?.firstResponder is NSText),
                  NSApp.keyWindow?.attachedSheet == nil
            else { return event }
            player.togglePlay()
            return nil
        }
    }
}

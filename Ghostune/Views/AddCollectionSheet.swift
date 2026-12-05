import AppKit
import SwiftUI

/// ⌘N: paste a TikTok collection (or video) link; Spooky reads it and downloads the sounds.
struct AddCollectionSheet: View {
    @Environment(LibraryManager.self) private var library
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var phase: Phase = .idle
    @FocusState private var focused: Bool
    @State private var showHelp = false

    enum Phase: Equatable {
        case idle, loading, success(Int, String), failure(String)
    }

    /// What the pasted link looks like (for the preview line).
    private var detected: (icon: String, title: String, subtitle: String)? {
        let t = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains("tiktok.com") else { return nil }
        if let c = LibraryManager.parseCollection(t) {
            return ("layers", c.title.isEmpty ? "Collection" : c.title, "Collection de @\(c.owner)")
        }
        if t.contains("/video/") { return ("film", "Vidéo TikTok", "Un seul son") }
        if t.contains("vm.tiktok") || t.contains("vt.tiktok") { return ("link", "Lien de partage TikTok", "Spooky va l'ouvrir") }
        return ("link", "Lien TikTok", t)
    }

    var body: some View {
        VStack(spacing: 18) {
            switch phase {
            case .loading:
                VStack(spacing: 12) {
                    Image("Spooky").resizable().frame(width: 72, height: 72)
                        .clipShape(.rect(cornerRadius: 18, style: .continuous))
                        .phaseAnimator([0.0, 1.0]) { v, p in
                            v.offset(y: p == 0 ? -5 : 5).rotationEffect(.degrees(p == 0 ? -3 : 3))
                        } animation: { _ in .easeInOut(duration: 0.9) }
                    Text("Spooky lit ta collection…").font(.title3.bold())
                    Text("Ça prend quelques secondes.").foregroundStyle(.secondary)
                    ProgressView().controlSize(.small)
                }
                .frame(maxWidth: .infinity, minHeight: 220)
            case .success(let n, let title):
                VStack(spacing: 12) {
                    Icon("circle-check", size: 56).foregroundStyle(Theme.gradient)
                    Text("\(sonsLabel(n)) trouvé\(n > 1 ? "s" : "") !").font(.title2.bold())
                    Text("« \(title) » est ajoutée. Spooky télécharge les sons en arrière-plan.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 220)
            default:
                form
            }
        }
        .padding(24)
        .frame(width: 520)
        .presentationBackground(Theme.card)
        .animation(.spring(duration: 0.4), value: phase)
        .interactiveDismissDisabled(phase == .loading)
        .onAppear {
            // A TikTok link already on the clipboard: paste it for the user.
            if link.isEmpty, let s = NSPasteboard.general.string(forType: .string), s.contains("tiktok.com") {
                link = s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            focused = true
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image("Spooky").resizable().frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ajouter une collection TikTok").font(.title2.bold())
                    Text("La collection doit être publique.").foregroundStyle(.secondary)
                }
            }

            TextField("", text: $link, prompt: Text("https://www.tiktok.com/@toi/collection/…").foregroundStyle(Theme.textSecondary))
                .font(.body.monospaced())
                .focused($focused)
                .themedField(focused: focused)
                .onSubmit { Task { await add() } }

            if let d = detected {
                HStack(spacing: 10) {
                    Icon(d.icon, size: 18).foregroundStyle(Theme.accent).frame(width: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(d.title).font(.headline).lineLimit(1)
                        Text(d.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.row, in: .rect(cornerRadius: 8, style: .continuous))
            }

            if case .failure(let msg) = phase {
                IconLabel(msg, icon: "circle-alert")
                    .font(.callout).foregroundStyle(Theme.failed)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button { withAnimation(.easeOut(duration: 0.2)) { showHelp.toggle() } } label: {
                HStack(spacing: 6) {
                    Icon("chevron-down", size: 13).rotationEffect(.degrees(showHelp ? 0 : -90))
                    Text("Où trouver le lien ?").font(.callout.weight(.medium))
                }
                .foregroundStyle(Theme.textSecondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if showHelp {
                Text("Dans TikTok : **Profil → Favoris → Collections**, ouvre une collection, puis **Partager → Copier le lien**. Un lien de vidéo fonctionne aussi. Depuis Safari, tu peux aussi utiliser **Partager → Ghostune**.")
                    .font(.callout).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }

            HStack {
                Spacer()
                Button("Annuler", role: .cancel) { dismiss() }
                    .buttonStyle(QuietPillStyle()).keyboardShortcut(.cancelAction)
                let empty = link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button("Ajouter") { Task { await add() } }
                    .buttonStyle(PillButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(empty)
                    .opacity(empty ? 0.4 : 1)
            }
        }
    }

    private func add() async {
        guard phase != .loading, !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        phase = .loading
        do {
            let c = try await library.addCollection(link: link)
            phase = .success(c.trackIDs.count, c.title)
            state.open(.collection(c.sourceURL))
            try? await Task.sleep(for: .seconds(1.3))
            dismiss()
        } catch {
            phase = .failure(error.localizedDescription)
        }
    }
}

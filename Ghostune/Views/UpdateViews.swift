import SwiftUI

/// Everything the window shows about an update: the top banner, the launch popup and the "up to date" answer.
private struct UpdateAnnouncements: ViewModifier {
    let updater: Updater

    func body(content: Content) -> some View {
        @Bindable var updater = updater
        content
            .environment(updater)
            .sheet(isPresented: $updater.showPopup) { UpdateSheet().environment(updater) }
            .alert("Mises à jour", isPresented: Binding(get: { updater.manualMessage != nil }, set: { if !$0 { updater.manualMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(updater.manualMessage ?? "") }
            .task { await updater.runChecks() }
    }
}

extension View {
    /// Looks for new versions and announces them (banner + popup).
    func updateAnnouncements(_ updater: Updater) -> some View {
        modifier(UpdateAnnouncements(updater: updater))
    }
}

/// "Rechercher des mises à jour…" in the Ghostune menu.
struct UpdateCommands: Commands {
    let updater: Updater

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Rechercher des mises à jour…") { Task { await updater.check(manual: true) } }
                .disabled(updater.isBusy)
        }
    }
}

/// Slim bar across the top while a newer version is waiting.
struct UpdateBanner: View {
    static let height: CGFloat = 44
    @Environment(Updater.self) private var updater

    var body: some View {
        HStack(spacing: 12) {
            Spacer(minLength: 0)
            switch updater.phase {
            case .downloading(let p):
                ProgressView(value: p).progressViewStyle(.linear).tint(Theme.accent).frame(width: 140)
                Text("Téléchargement de Ghostune \(version) · \(Int(p * 100)) %")
            case .installing:
                ProgressView().controlSize(.small)
                Text("Installation… Ghostune va se relancer")
            case .failed(let message):
                Icon("circle-alert", size: 15).foregroundStyle(Theme.failed)
                Text(message).lineLimit(1)
                action("Réessayer")
            default:
                Icon("circle-arrow-down", size: 15).foregroundStyle(Theme.accent)
                Text("Ghostune \(version) est disponible")
                action("Mettre à jour")
                Button("Détails") { updater.showPopup = true }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 100)   // clear of the window buttons
        .frame(height: Self.height)
        .overlay(alignment: .trailing) {
            if !updater.isBusy {
                Button { updater.bannerClosed = true } label: { Icon("x", size: 13) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.trailing, 16)
                    .help("Masquer jusqu'au prochain lancement")
            }
        }
        .background(Theme.accent.opacity(0.14))
        .background(Theme.background)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.accent.opacity(0.3)).frame(height: 1) }
    }

    private var version: String { updater.available?.version ?? "" }

    private func action(_ title: String) -> some View {
        Button(title) { Task { await updater.install() } }
            .buttonStyle(.plain)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(Theme.accent, in: .capsule)
            .foregroundStyle(Theme.accentInk)
            .disabled(updater.isBusy)
    }
}

/// Shown once when a new version appears (and from the menu).
struct UpdateSheet: View {
    @Environment(Updater.self) private var updater
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Image("Spooky")
                .resizable()
                .frame(width: 76, height: 76)
                .clipShape(.rect(cornerRadius: 18, style: .continuous))
                .shadow(color: Theme.accent.opacity(0.45), radius: 16, y: 5)
                .padding(.top, 8)

            if let release = updater.available {
                VStack(spacing: 4) {
                    Text("Ghostune \(release.version) est là 👻").font(.title2.bold())
                    Text("Tu as la version \(updater.currentVersion).")
                        .foregroundStyle(Theme.textSecondary)
                }
                if !release.notes.isEmpty {
                    ScrollView {
                        Text(notes(release.notes))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: 170)
                    .background(Theme.card, in: .rect(cornerRadius: 10, style: .continuous))
                }
            }

            progress

            HStack {
                Button("Plus tard") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(updater.isBusy)
                Spacer()
                Button {
                    Task { await updater.install() }
                } label: {
                    Text(failed ? "Réessayer" : "Mettre à jour maintenant").frame(minWidth: 160)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(updater.isBusy)
            }
        }
        .padding(24)
        .frame(width: 440)
        .background(Theme.background)
        .interactiveDismissDisabled(updater.isBusy)
        .onChange(of: updater.available) { _, new in if new == nil { dismiss() } }
    }

    private var failed: Bool { if case .failed = updater.phase { true } else { false } }

    @ViewBuilder
    private var progress: some View {
        switch updater.phase {
        case .downloading(let p):
            VStack(spacing: 6) {
                ProgressView(value: p).tint(Theme.accent)
                Text("Téléchargement… \(Int(p * 100)) %").font(.caption).foregroundStyle(Theme.textSecondary)
            }
        case .installing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Installation… Ghostune va se relancer.").font(.caption).foregroundStyle(Theme.textSecondary)
            }
        case .failed(let message):
            IconLabel(message, icon: "circle-alert").font(.caption).foregroundStyle(Theme.failed)
                .frame(maxWidth: .infinity, alignment: .leading)
        default:
            Text("Ghostune se télécharge, s'installe et se relance tout seul. Ta bibliothèque ne bouge pas.")
                .font(.caption).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
        }
    }

    /// GitHub release notes are Markdown bullets: show them as lines of text.
    private func notes(_ markdown: String) -> AttributedString {
        let text = markdown.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.hasPrefix("- ") || $0.hasPrefix("* ") ? "•  " + $0.dropFirst(2) : String($0) }
            .joined(separator: "\n")
        return (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

/// Réglages › Mises à jour.
struct UpdateSettings: View {
    @Environment(Updater.self) private var updater

    var body: some View {
        Form {
            Section {
                LabeledContent("Version installée") { Text(updater.currentVersion).monospacedDigit() }
                if let release = updater.available {
                    LabeledContent {
                        Button(updater.isBusy ? "En cours…" : "Mettre à jour") { Task { await updater.install() } }
                            .disabled(updater.isBusy)
                    } label: {
                        Text("Ghostune \(release.version) est disponible")
                        Text("Téléchargement et installation automatiques")
                    }
                    if case .downloading(let p) = updater.phase { ProgressView(value: p).tint(Theme.accent) }
                    if case .failed(let message) = updater.phase {
                        IconLabel(message, icon: "circle-alert").foregroundStyle(Theme.failed)
                    }
                } else {
                    IconLabel("Tu as la dernière version.", icon: "circle-check").foregroundStyle(.secondary)
                }
                LabeledContent("Vérification") {
                    HStack {
                        if updater.phase == .checking { ProgressView().controlSize(.small) }
                        Button("Rechercher des mises à jour") { Task { await updater.check(manual: true) } }
                            .disabled(updater.isBusy)
                    }
                }
            } footer: {
                Text("Ghostune cherche une nouvelle version à chaque ouverture, puis toutes les quelques heures.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

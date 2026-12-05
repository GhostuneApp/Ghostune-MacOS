import AppKit
import SwiftUI

/// One line of the app's own context menu (right-click, •••): an action, a divider, or a group that unfolds.
struct MenuEntry: Identifiable {
    let id = UUID()
    var title = ""
    var icon: String?
    var destructive = false
    var children: [MenuEntry] = []
    var isDivider = false
    var run: (() -> Void)?

    static let divider = MenuEntry(isDivider: true)

    static func action(_ title: String, icon: String? = nil, destructive: Bool = false, _ run: @escaping () -> Void) -> MenuEntry {
        MenuEntry(title: title, icon: icon, destructive: destructive, run: run)
    }

    static func group(_ title: String, icon: String? = nil, _ children: [MenuEntry]) -> MenuEntry {
        MenuEntry(title: title, icon: icon, children: children)
    }

    static func link(_ title: String, icon: String? = nil, url: URL) -> MenuEntry {
        .action(title, icon: icon) { NSWorkspace.shared.open(url) }
    }
}

// MARK: - Panel

/// Shows the menu in a small borderless panel at the pointer: the system menu can't take the app's look.
@MainActor
final class ContextMenuPresenter {
    static let shared = ContextMenuPresenter()

    private final class Host<V: View>: NSHostingView<V> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private var panel: NSPanel?
    private var monitors: [Any] = []
    private var anchor = NSPoint.zero   // top-left corner of the menu

    func show(_ entries: [MenuEntry], at point: NSPoint = NSEvent.mouseLocation) {
        close()
        guard !entries.isEmpty else { return }
        let host = Host(rootView: MenuPanel(entries: entries, close: { [weak self] in self?.close() },
                                            onSize: { [weak self] in self?.resize(to: $0) }))
        let size = host.fittingSize
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.contentView = host
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.transient, .ignoresCycle]
        anchor = point
        panel = p
        place(size)
        p.orderFrontRegardless()

        let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let m = NSEvent.addLocalMonitorForEvents(matching: mouse, handler: { [weak self] e in
            if e.window !== self?.panel { self?.close() }
            return e
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mouse, handler: { [weak self] _ in
            Task { @MainActor in self?.close() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if e.keyCode == 53 { self?.close(); return nil }   // esc
            return e
        }) { monitors.append(m) }
        monitors.append(NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        })
    }

    func close() {
        for m in monitors {
            if m is NSObjectProtocol, !(m is NSEvent) { NotificationCenter.default.removeObserver(m) } else { NSEvent.removeMonitor(m) }
        }
        monitors = []
        panel?.orderOut(nil)
        panel = nil
    }

    private func resize(to size: CGSize) {
        guard panel != nil, size.width > 0, size.height > 0 else { return }
        place(size)
    }

    /// Top-left at the pointer, nudged back inside the screen.
    private func place(_ size: CGSize) {
        guard let panel else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(anchor) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        var origin = NSPoint(x: anchor.x, y: anchor.y - size.height)
        if origin.x + size.width > area.maxX { origin.x = area.maxX - size.width - 6 }
        if origin.y < area.minY { origin.y = min(anchor.y, area.maxY - size.height) }
        origin.x = max(origin.x, area.minX + 6)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

private struct MenuPanel: View {
    let entries: [MenuEntry]
    let close: () -> Void
    let onSize: (CGSize) -> Void
    @State private var open: UUID?

    var body: some View {
        VStack(spacing: 1) {
            ForEach(entries) { entry in
                if entry.isDivider {
                    Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.vertical, 4).padding(.horizontal, 6)
                } else {
                    row(entry, level: 0)
                    if open == entry.id {
                        ForEach(entry.children) { child in
                            if child.isDivider {
                                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.vertical, 3).padding(.leading, 30).padding(.trailing, 6)
                            } else {
                                row(child, level: 1)
                            }
                        }
                    }
                }
            }
        }
        .padding(6)
        .frame(width: 270)
        .background(Theme.card, in: .rect(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { onSize($0) }
    }

    private func row(_ entry: MenuEntry, level: Int) -> some View {
        MenuItemRow(entry: entry, level: level, expanded: open == entry.id) {
            if entry.children.isEmpty {
                close()
                DispatchQueue.main.async { entry.run?() }
            } else {
                withAnimation(.easeOut(duration: 0.15)) { open = open == entry.id ? nil : entry.id }
            }
        }
    }
}

private struct MenuItemRow: View {
    let entry: MenuEntry
    let level: Int
    let expanded: Bool
    let action: () -> Void
    @State private var hover = false

    private var tint: Color { entry.destructive ? Theme.failed : .white }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if level == 0 {
                    Group {
                        if let icon = entry.icon { Icon(icon, size: 15) } else { Color.clear }
                    }
                    .frame(width: 20)
                    .foregroundStyle(entry.destructive ? Theme.failed : (hover ? Theme.accent : Theme.textSecondary))
                } else {
                    Color.clear.frame(width: 20)
                }
                Text(entry.title).font(.body.weight(.medium)).foregroundStyle(tint).lineLimit(1)
                Spacer(minLength: 12)
                if !entry.children.isEmpty {
                    Icon("chevron-down", size: 13).foregroundStyle(Theme.textSecondary)
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(hover ? (entry.destructive ? Theme.failed.opacity(0.12) : Color.white.opacity(0.08)) : .clear,
                        in: .rect(cornerRadius: 6, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - Right click

extension View {
    /// Replaces the system right-click menu with the app's own. The entries are built when the menu opens.
    func appContextMenu(_ entries: @escaping () -> [MenuEntry]) -> some View {
        overlay(RightClickCatcher { ContextMenuPresenter.shared.show(entries()) })
    }
}

/// Sits over a view and only takes right-clicks (ctrl-click too): every other event goes through to the view below.
private struct RightClickCatcher: NSViewRepresentable {
    let onRightClick: () -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView() }
    func updateNSView(_ view: CatcherView, context: Context) { view.onRightClick = onRightClick }

    final class CatcherView: NSView {
        var onRightClick: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let e = NSApp.currentEvent else { return nil }
            let secondary = e.type == .rightMouseDown || (e.type == .leftMouseDown && e.modifierFlags.contains(.control))
            return secondary ? super.hitTest(point) : nil
        }
        override func rightMouseDown(with event: NSEvent) { onRightClick?() }
        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) { onRightClick?() } else { super.mouseDown(with: event) }
        }
    }
}

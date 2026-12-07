import SwiftUI
import AppKit
import KeyboardShortcuts

/// Translucent header material.
private struct HeaderVisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .headerView
        v.blendingMode = .withinWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Background view that moves the window when dragged. The panel's isMovableByWindowBackground is off,
/// so this is the only drag handle besides the native titlebar strip.
private final class DragHandleView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragHandleView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct ProviderSwitcherBar: View {
    static let height: CGFloat = 38
    static let trafficLightInset: CGFloat = 72

    /// Below this panel width the provider pills show only their icon.
    static let compactWidth: CGFloat = 560   // header holds 8 buttons (~190 pt) beside the pills

    let container: DependencyContainer
    @State private var barWidth: CGFloat = 520
    @ObservedObject private var store: ProviderStore
    @ObservedObject private var manager: ProviderWebManager
    @ObservedObject private var overlay: OverlayPanelController

    init(container: DependencyContainer) {
        self.container = container
        self.store = container.store
        self.manager = container.manager
        self.overlay = container.overlay
    }

    var body: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: Self.trafficLightInset, height: 1)

            // Vertical wheel deltas scroll horizontally for free: with no vertical content, AppKit's
            // horizontal-only scroll view forwards them. The active pill is kept centered below.
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(store.visibleProviders.enumerated()), id: \.element.id) { index, provider in
                            ProviderPill(
                                provider: provider,
                                index: index,
                                isActive: provider.id == manager.activeProviderID,
                                iconOnly: barWidth < Self.compactWidth
                            ) { manager.selectProvider(provider.id) }
                            .id(provider.id)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onChange(of: manager.activeProviderID) { _, id in
                    guard let id else { return }
                    withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
                }
                .onAppear {
                    if let id = manager.activeProviderID { proxy.scrollTo(id, anchor: .center) }
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 0) {
                barButton("chevron.left", "Back (⌘[)", enabled: manager.canGoBack) { container.perform(.back) }
                barButton("chevron.right", "Forward (⌘])", enabled: manager.canGoForward) { container.perform(.forward) }
                barButton("square.and.pencil", "New Chat" + Self.hint(.newChat)) { container.perform(.newChat) }
                barButton(overlay.isPinned ? "pin.fill" : "pin",
                          overlay.isPinned ? "Pinned: stays open" + Self.hint(.togglePin, "to unpin")
                                           : "Unpinned: hides when focus is lost" + Self.hint(.togglePin, "to pin")) {
                    container.perform(.togglePin)
                }
                barButton("text.bubble", "Quick Prompt Bar (⌘L)") { container.perform(.togglePromptBar) }
                barButton("camera.viewfinder", "Capture Screen" + Self.hint(.captureScreen)) { container.perform(.captureScreen) }
                barButton("gearshape", "Settings (⌘,)") { container.perform(.openSettings) }
                moreMenu
            }
            .padding(.trailing, 8)
        }
        .frame(height: Self.height)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .background(
            ZStack {
                HeaderVisualEffect()
                WindowDragArea()
            }
        )
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }

    /// "⋯" menu: everything that doesn't need to be one click away, with its shortcut hint.
    private var moreMenu: some View {
        Menu {
            Button { container.perform(.reload) } label: { Text("Reload") }
                .keyboardShortcut("r", modifiers: .command)
            Button { container.perform(.zoomOut) } label: { Text("Zoom Out") }
                .keyboardShortcut("-", modifiers: .command)
            Button { container.perform(.zoomIn) } label: { Text("Zoom In") }
                .keyboardShortcut("+", modifiers: .command)
            Button { container.perform(.zoomReset) } label: { Text("Actual Size") }
                .keyboardShortcut("0", modifiers: .command)
            Divider()
            Button { container.perform(.pasteClipboard) } label: { Text("Paste Clipboard") }
            Button { container.perform(.openInBrowser) } label: { Text("Open in Default Browser") }
            Divider()
            Button { container.perform(.openSettings) } label: { Text("Settings…") }
                .keyboardShortcut(",", modifiers: .command)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 22, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
    }

    /// " (⌘N)" from the user's current binding, or "" when unset. `suffix` gives " (⌘P to pin)".
    private static func hint(_ name: KeyboardShortcuts.Name, _ suffix: String? = nil) -> String {
        guard let shortcut = KeyboardShortcuts.getShortcut(for: name) else { return "" }
        return " (\(shortcut.description)" + (suffix.map { " \($0)" } ?? "") + ")"
    }

    private func barButton(_ symbol: String, _ help: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 22, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(help)
    }
}

private struct ProviderPill: View {
    let provider: AIProvider
    let index: Int
    let isActive: Bool
    let iconOnly: Bool
    let action: () -> Void

    private var isSymbol: Bool { NSImage(systemSymbolName: provider.icon, accessibilityDescription: nil) != nil }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isSymbol {
                    Image(systemName: provider.icon).font(.system(size: 11))
                } else {
                    Text(provider.icon).font(.system(size: 11))
                }
                if !iconOnly {
                    Text(provider.name).font(.system(size: 12, weight: isActive ? .semibold : .regular)).lineLimit(1)
                }
                if index < 9 && !iconOnly {
                    Text("⌘\(index + 1)")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, iconOnly ? 6 : 8)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isActive ? Color.accentColor.opacity(0.28) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(provider.name)" + (index < 9 ? " (⌘\(index + 1))" : ""))
    }
}

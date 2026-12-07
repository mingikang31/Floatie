import AppKit
import SwiftUI

/// Owns the one and only Settings window. Every entry point (gear, ⌘,, status menu, main menu, relaunch)
/// shows this window. There is intentionally no SwiftUI `Settings { }` scene (see AetherOverlayApp.swift).
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var hasBeenCentered = false
    /// Level of the overlay panel; the settings window sits one level above it.
    private let panelLevel: @MainActor () -> NSWindow.Level

    init(panelLevel: @escaping @MainActor () -> NSWindow.Level) {
        self.panelLevel = panelLevel
        super.init()
    }

    /// Called after the window closed / resigned key. Wired by the DependencyContainer.
    var onClose: (@MainActor () -> Void)?
    var onResignKey: (@MainActor () -> Void)?

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    func windowDidResignKey(_ notification: Notification) {
        onResignKey?()
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        refreshLevel()
        if !hasBeenCentered {
            window.center()
            hasBeenCentered = true
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Re-evaluated on every show and whenever "float above fullscreen" changes.
    func refreshLevel() {
        window?.level = NSWindow.Level(rawValue: max(panelLevel().rawValue, NSWindow.Level.floating.rawValue) + 1)
    }

    private func makeWindow() -> NSWindow {
        let controller = NSHostingController(rootView: SettingsView())
        let w = NSWindow(contentViewController: controller)
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.title = "AetherOverlay Settings"
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.collectionBehavior = FloatingOverlayPanel.overlayCollectionBehavior
        w.delegate = self
        return w
    }
}

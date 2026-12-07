import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var container: DependencyContainer?
    private var cancellables: Set<AnyCancellable> = []
    nonisolated(unsafe) private var relaunchObserver: NSObjectProtocol?

    /// Posted by a second instance (relaunch while running) so the running one opens Settings.
    private static let openSettingsNotification = Notification.Name("com.aetheroverlay.app.openSettings")

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Relaunch while running (e.g. `open -n`): hand over to the running instance and open its Settings.
        if let bundleID = Bundle.main.bundleIdentifier {
            let me = NSRunningApplication.current
            let mine = (me.launchDate ?? .distantFuture, me.processIdentifier)
            // Defer only to an instance that started earlier (ties: lower pid), so a simultaneous double launch
            // leaves exactly one survivor instead of both quitting.
            let older = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { other in
                guard other != me else { return false }
                let theirs = (other.launchDate ?? .distantFuture, other.processIdentifier)
                return theirs.0 < mine.0 || (theirs.0 == mine.0 && theirs.1 < mine.1)
            }
            if !older.isEmpty {
                DistributedNotificationCenter.default().postNotificationName(Self.openSettingsNotification, object: nil, userInfo: nil, deliverImmediately: true)
                NSApp.terminate(nil)
                return
            }
        }
        relaunchObserver = DistributedNotificationCenter.default().addObserver(
            forName: Self.openSettingsNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.container?.openSettings() }
        }

        let settings = AppSettings.shared
        NSApp.setActivationPolicy(settings.showDockIcon ? .regular : .accessory)

        let container = DependencyContainer()
        self.container = container

        ShortcutManager.register(
            onToggle: { [weak container] in container?.overlay.toggle() },
            onQuickAsk: { [weak container] in container?.quickAsk() },
            onCaptureScreen: { [weak container] in
                guard let container else { return }
                Task { await container.captureScreen() }
            }
        )

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "AetherOverlay")
        let menu = NSMenu()
        let toggle = NSMenuItem(title: "Toggle Overlay", action: #selector(toggleOverlay), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit AetherOverlay", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        item.isVisible = settings.showMenuBarIcon
        statusItem = item

        settings.$showMenuBarIcon.dropFirst().sink { [weak self] visible in self?.statusItem?.isVisible = visible }.store(in: &cancellables)
        settings.$showDockIcon.dropFirst().sink { [weak self] visible in
            NSApp.setActivationPolicy(visible ? .regular : .accessory)
            // Changing the policy can drop activation; bring the (Settings) window back to the front.
            DispatchQueue.main.async { MainActor.assumeIsolated { _ = self; NSApp.activate() } }
        }.store(in: &cancellables)
    }

    /// Dock-icon click / Finder relaunch while running: with both icons hidden this is the way back in.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        container?.openSettings()
        return true
    }

    @objc private func toggleOverlay() {
        container?.overlay.toggle()
    }

    @objc private func openSettings() {
        container?.openSettings()
    }

    /// Target of the main menu's "Settings…" (⌘,) item.
    @objc func openSettingsFromMenu(_ sender: Any?) {
        container?.openSettings()
    }

    /// Nothing in this app should come back from macOS window restoration (no stale Settings window at launch).
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}

import AppKit
import Combine

@MainActor
final class OverlayPanelController: NSObject, NSWindowDelegate, ObservableObject {
    private let panel: FloatingOverlayPanel
    private let frameStore: WindowFrameStore
    /// App to hand focus back to on hide. Settable so screen capture can preserve it across a hide/show.
    var previousApp: NSRunningApplication?
    private var isPositioning = false
    private let settings: AppSettings
    private var cancellables: Set<AnyCancellable> = []

    /// Pinned (sticky, default) = stays open when focus moves elsewhere; unpinned = hides when it resigns key.
    /// Single source of truth is `AppSettings.isPinned` (the Settings picker and the header pin share it).
    var isPinned: Bool {
        get { settings.isPinned }
        set { settings.isPinned = newValue }
    }
    private var saveWork: DispatchWorkItem?
    nonisolated(unsafe) private var activationObserver: NSObjectProtocol?


    var isVisible: Bool { panel.isVisible }

    /// The panel window (parent of OAuth popups, target of focus / paste actions).
    var panelWindow: NSWindow { panel }

    var panelLevel: NSWindow.Level { panel.level }

    var commandHandler: (@MainActor (OverlayCommand) -> Void)? {
        get { panel.commandHandler }
        set { panel.commandHandler = newValue }
    }

    init(frameStore: WindowFrameStore = WindowFrameStore(), settings: AppSettings = .shared) {
        self.panel = FloatingOverlayPanel()
        self.frameStore = frameStore
        self.settings = settings
        super.init()
        // Live-apply settings.
        settings.$isPinned.dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        settings.$floatAboveFullscreen.sink { [weak self] on in self?.panel.floatAboveFullscreen = on }.store(in: &cancellables)
        settings.$opacity.sink { [weak self] value in self?.panel.alphaValue = CGFloat(value) }.store(in: &cancellables)
        settings.$appearance.sink { [weak self] mode in
            NSApp?.appearance = mode.nsAppearance
            self?.panel.appearance = mode.nsAppearance
        }.store(in: &cancellables)
        panel.delegate = self
        panel.onDismiss = { [weak self] in self?.hide() }
        let myPID = NSRunningApplication.current.processIdentifier
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != myPID else { return }
            MainActor.assumeIsolated { self?.previousApp = app }
        }
    }

    /// Installs the (SwiftUI-hosting) content view.
    func install(contentView: NSView) {
        panel.setRoundedContent(contentView)
    }

    deinit {
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
    }

    func toggle() {
        if panel.isVisible && panel.isKeyWindow { hide() } else { show() }
    }

    /// Invoked after the panel is shown with `autoFocus: true`; the container focuses the page's chat box.
    var onShown: (@MainActor () -> Void)?

    func show(autoFocus: Bool = true) {
        let me = NSRunningApplication.current
        if !panel.isVisible {
            let front = NSWorkspace.shared.frontmostApplication
            if let front, front.processIdentifier != me.processIdentifier { previousApp = front }
            position()
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if autoFocus { onShown?() }
    }

    /// Idempotent: a second call (e.g. cancelOperation plus the page's Esc message) is a no-op.
    func hide(restoreFocus: Bool = true) {
        guard panel.isVisible else { return }
        saveWork?.cancel()
        saveWork = nil
        saveFrame()
        panel.orderOut(nil)
        let app = previousApp
        previousApp = nil
        if restoreFocus, let app, !app.isTerminated {
            app.activate()
        }
    }

    // MARK: - Positioning

    private func screenUnderMouse() -> NSScreen {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func position() {
        let screen = screenUnderMouse()
        isPositioning = true
        defer { isPositioning = false }
        let saved = frameStore.frame(for: screen)
        if settings.positionMode == .remember, let saved {
            panel.setFrame(saved, display: false)
            return
        }
        // "Center on Active Screen" keeps the remembered size but always centers on the screen under the mouse.
        let size = saved?.size ?? panel.frame.size
        let vf = screen.visibleFrame
        let origin = NSPoint(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2)
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
    }

    private func saveFrame() {
        guard let screen = panel.screen else { return }
        frameStore.save(panel.frame, for: screen)
    }

    // MARK: - NSWindowDelegate

    func windowDidMove(_ notification: Notification) {
        if !isPositioning && panel.isVisible { scheduleSave() }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        scheduleSave()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !isPinned else { return }
        // Defer: the new key window is not set yet. Stay open if it is one of our own windows
        // (OAuth popup, NSOpenPanel, Settings, an attached sheet).
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isPinned, self.panel.isVisible, !self.panel.isKeyWindow else { return }
                // Stay open while another of our own windows (Settings, an OAuth popup, an open panel) is key.
                if NSApp.isActive, let key = NSApp.keyWindow, key !== self.panel { return }
                if self.panel.attachedSheet != nil { return }
                self.hide(restoreFocus: false)
            }
        }
    }

    /// Re-checks auto-hide for an unpinned panel after Settings or a popup resigned key: if the app is no longer
    /// active (the user clicked into another app) the panel hides too.
    func recheckAutoHide() {
        guard !isPinned else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isPinned, self.panel.isVisible, !self.panel.isKeyWindow else { return }
                if NSApp.isActive { return }   // focus moved to another of our own windows
                self.hide(restoreFocus: false)
            }
        }
    }

    /// After Settings closes with the overlay hidden: give focus back to the app the user came from, or hide
    /// our app so it doesn't linger frontmost with no windows.
    func restorePreviousAppOrHide() {
        guard !panel.isVisible else { return }
        if let app = previousApp, !app.isTerminated, app.processIdentifier != NSRunningApplication.current.processIdentifier {
            app.activate()
        } else {
            NSApp.hide(nil)
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.saveFrame() }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
}

import AppKit
import SwiftUI
import Combine

/// Shared @MainActor holder for the long-lived app objects and the command dispatcher.
@MainActor
final class DependencyContainer: ObservableObject {
    let store: ProviderStore
    let manager: ProviderWebManager
    let overlay: OverlayPanelController
    let settingsWindow: SettingsWindowController
    let prompt: QuickPromptModel
    let settings: AppSettings
    private(set) var providerHotkeys: ProviderHotkeys?
    /// The live container (read by `SettingsView`, which is hosted by `SettingsWindowController`).
    private(set) static var current: DependencyContainer?
    private var isCapturing = false
    private var cancellables: Set<AnyCancellable> = []

    init() {
        let settings = AppSettings.shared
        self.settings = settings
        let store = ProviderStore()
        self.store = store
        let initialUA = settings.customUserAgent.trimmingCharacters(in: .whitespacesAndNewlines)
        let manager = ProviderWebManager(store: store, customUserAgent: initialUA.isEmpty ? nil : initialUA)
        self.manager = manager
        let overlay = OverlayPanelController(settings: settings)
        self.overlay = overlay
        self.settingsWindow = SettingsWindowController(panelLevel: { [weak overlay] in overlay?.panelLevel ?? .floating })
        let prompt = QuickPromptModel(manager: manager, settings: settings)
        self.prompt = prompt
        manager.panelLevelProvider = { [weak overlay] in overlay?.panelLevel ?? .floating }
        prompt.onReturnFocusToWeb = { [weak manager] in manager?.focusWebView() }
        manager.onEscape = { [weak overlay] in overlay?.hide() }
        overlay.onShown = { [weak self] in self?.autoFocusComposer() }
        // Auto-focus the chat box after a provider switch.
        manager.$activeProviderID.dropFirst().removeDuplicates().sink { [weak self] _ in
            self?.autoFocusComposer()
        }.store(in: &cancellables)
        self.settingsWindow.onClose = { [weak overlay] in
            // windowWillClose fires before the window is hidden: look again on the next turn.
            DispatchQueue.main.async { MainActor.assumeIsolated { overlay?.restorePreviousAppOrHide() } }
        }
        self.settingsWindow.onResignKey = { [weak overlay] in overlay?.recheckAutoHide() }
        manager.onPopupResignKey = { [weak overlay] in overlay?.recheckAutoHide() }
        manager.parentWindowProvider = { [weak overlay] in overlay?.panelWindow }
        overlay.commandHandler = { [weak self] command in self?.perform(command) }
        let host = NSHostingView(rootView: OverlayRootView(container: self))
        overlay.install(contentView: host)

        // Settings that live in the web layer.
        settings.$customUserAgent.sink { [weak manager] ua in
            manager?.customUserAgent = ua.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : ua.trimmingCharacters(in: .whitespacesAndNewlines)
        }.store(in: &cancellables)
        settings.$suspendMinutes.sink { [weak manager] minutes in manager?.suspendAfterMinutes = minutes }.store(in: &cancellables)
        settings.$maxLoadedProviders.sink { [weak manager] limit in manager?.maxLoadedProviders = limit }.store(in: &cancellables)
        // The settings window sits one level above the panel; keep that true when the panel level changes.
        // @Published emits before the new value lands, so re-read the panel level on the next turn.
        settings.$floatAboveFullscreen.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.settingsWindow.refreshLevel()
                    self?.manager.refreshPopupLevels()
                }
            }
        }.store(in: &cancellables)
        ShortcutManager.disableInOverlayHotkeys()
        providerHotkeys = ProviderHotkeys(store: store) { [weak self] id in self?.summon(providerID: id) }
        Self.current = self
    }

    func perform(_ command: OverlayCommand) {
        switch command {
        case .reload: manager.reload()
        case .newChat: manager.newChat()
        case .zoomIn: manager.zoomIn()
        case .zoomOut: manager.zoomOut()
        case .zoomReset: manager.zoomReset()
        case .back: manager.goBack()
        case .forward: manager.goForward()
        case .switchProvider(let index): manager.selectProvider(at: index)
        case .togglePin: overlay.isPinned.toggle()
        case .hide: overlay.hide()
        case .openSettings: openSettings()
        case .openInBrowser: manager.openCurrentInBrowser()
        case .togglePromptBar: setPromptBar(visible: !prompt.isVisible)
        case .focusPromptBar:
            if prompt.isVisible && isPromptFocused { setPromptBar(visible: false) } else { setPromptBar(visible: true) }
        case .captureScreen: Task { await captureScreen() }
        case .pasteClipboard: Task { await manager.pasteClipboard() }
        }
    }

    /// Direct-summon hotkey: switch to the provider first (so the composer focus targets it), then show.
    func summon(providerID: UUID) {
        manager.selectProvider(providerID)
        overlay.show()
    }

    func openSettings() {
        settingsWindow.show()
    }

    // MARK: - Quick prompt bar / focus

    private var isPromptFocused: Bool { overlay.panelWindow.firstResponder is PromptTextView }

    private func setPromptBar(visible: Bool) {
        prompt.isVisible = visible
        if visible {
            prompt.requestFocus()
        } else {
            DispatchQueue.main.async { [manager] in manager.focusWebView() }
        }
    }

    /// Focuses the page's chat box unless the prompt bar is visible and focused.
    private func autoFocusComposer() {
        let window = overlay.panelWindow
        if prompt.isVisible && window.firstResponder is PromptTextView { return }
        Task { @MainActor [manager, overlay] in
            await manager.focusComposer(skipIf: { overlay.panelWindow.firstResponder is PromptTextView })
        }
    }

    /// "Quick Ask" hotkey: show the panel with the bar visible and focused (no composer auto-focus).
    func quickAsk() {
        prompt.isVisible = true
        overlay.show(autoFocus: false)
        prompt.requestFocus()
    }

    // MARK: - Screen capture

    /// Hides the panel (no previous-app reactivation), lets the user pick a region with `screencapture`, then
    /// re-shows the panel and pastes the image into the chat box. macOS asks for Screen Recording permission
    /// on first use.
    func captureScreen() async {
        guard !isCapturing else { return }
        isCapturing = true
        defer { isCapturing = false }
        // Remember the app to hand focus back to later (hide(restoreFocus: false) clears it).
        let myPID = NSRunningApplication.current.processIdentifier
        let previous = overlay.isVisible
            ? overlay.previousApp
            : NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == myPID ? nil : $0 }
        overlay.hide(restoreFocus: false)
        overlay.previousApp = previous
        try? await Task.sleep(for: .milliseconds(150))   // let the window server drop the panel before capture
        // The hotkey fires on key-down: wait (up to ~1s) until ⌥/⇧ are released so they don't alter the
        // region drag (⌥ = resize from centre, ⇧ = axis lock) in `screencapture -i`.
        for _ in 0..<20 where !NSEvent.modifierFlags.intersection([.option, .shift, .command, .control]).isEmpty {
            try? await Task.sleep(for: .milliseconds(50))
        }
        let outcome = await ScreenCaptureHelper.captureRegion()
        overlay.show(autoFocus: false)
        overlay.previousApp = previous
        if outcome == .captured { await manager.pasteClipboard() }
    }
}

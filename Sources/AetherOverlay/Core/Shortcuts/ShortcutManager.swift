import AppKit
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    // Name is not Sendable (still true in 1.17.0), so a static must be main-actor isolated.
    @MainActor static let toggleOverlay = Self("toggleOverlay", default: .init(.space, modifiers: [.option]))
    /// Shows the overlay with the quick prompt bar visible and focused. No default; set in Settings.
    @MainActor static let quickAsk = Self("quickAsk")
    /// Summon + capture a screen region (spec §4.3: Option+Shift+Space).
    @MainActor static let captureScreen = Self("captureScreen", default: .init(.space, modifiers: [.option, .shift]))

    // In-overlay shortcuts. These are matched by FloatingOverlayPanel.performKeyEquivalent and must NEVER be
    // global hotkeys (no onKeyUp / onKeyDown for them). KeyboardShortcuts registers a Carbon hotkey whenever
    // a shortcut is stored (default or via the recorder), so `ShortcutManager.disableInOverlayHotkeys()`
    // unregisters them again.
    @MainActor static let newChat = Self("newChat", default: .init(.n, modifiers: [.command]))
    @MainActor static let togglePin = Self("togglePin", default: .init(.p, modifiers: [.command]))
}

@MainActor
enum ShortcutManager {
    /// Names that are only matched inside the overlay.
    static var inOverlayNames: [KeyboardShortcuts.Name] { [.newChat, .togglePin] }

    /// Stored shortcuts stay (the panel reads them with `getShortcut`), but the Carbon registration that
    /// KeyboardShortcuts creates on every `setShortcut` is removed so ⌘N / ⌘P are not stolen system-wide.
    static func disableInOverlayHotkeys() {
        KeyboardShortcuts.disable(inOverlayNames)
    }

    /// The in-overlay command bound to this key event by the user's (recordable) shortcuts, if any.
    /// Requires Command or Control so a bare-key / Option binding can never swallow typing in the page.
    static func inOverlayCommand(for event: NSEvent) -> OverlayCommand? {
        let flags = KeyEquivalents.flags(event)
        guard flags.contains(.command) || flags.contains(.control) else { return nil }
        func matches(_ name: KeyboardShortcuts.Name) -> Bool {
            guard let s = KeyboardShortcuts.getShortcut(for: name) else { return false }
            return s.carbonKeyCode == Int(event.keyCode)
                && s.modifiers.intersection([.command, .shift, .option, .control]) == flags
        }
        if matches(.newChat) { return .newChat }
        if matches(.togglePin) { return .togglePin }
        return nil
    }

    /// Registers the global hotkeys.
    static func register(
        onToggle: @escaping @MainActor () -> Void,
        onQuickAsk: @escaping @MainActor () -> Void,
        onCaptureScreen: @escaping @MainActor () -> Void
    ) {
        // Key-down, not key-up: the overlay reacts the moment the chord is pressed instead of on release.
        // (Carbon hotkey "pressed" events do not auto-repeat, so holding the chord fires once.)
        KeyboardShortcuts.onKeyDown(for: .toggleOverlay) { Task { @MainActor in onToggle() } }
        KeyboardShortcuts.onKeyDown(for: .quickAsk) { Task { @MainActor in onQuickAsk() } }
        KeyboardShortcuts.onKeyDown(for: .captureScreen) { Task { @MainActor in onCaptureScreen() } }
    }
}

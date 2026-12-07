import AppKit

@MainActor
final class FloatingOverlayPanel: NSPanel {
    /// Invoked when the user dismisses the panel (Escape). Set by the controller.
    var onDismiss: (() -> Void)?

    init(contentRect: NSRect = NSRect(x: 0, y: 0, width: 520, height: 680)) {
        super.init(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        level = .floating
        collectionBehavior = Self.overlayCollectionBehavior
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        // Dragging is done by the header's drag view only, so drags on web content never move the window.
        isMovableByWindowBackground = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // No show/hide window animation: summon and dismiss via the hotkey should be instant.
        animationBehavior = .none
        isRestorable = false
        minSize = NSSize(width: 320, height: 240)
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
    }

    // .canJoinAllSpaces and .moveToActiveSpace are mutually exclusive in AppKit
    // (setting both raises NSInvalidArgumentException), so only the former is used.
    static let overlayCollectionBehavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

    /// Vertically centers the traffic-light buttons in the 38pt header. Best effort: it relies on the private
    /// titlebar view hierarchy (button -> titlebar view -> titlebar container), and AppKit re-lays those out on
    /// resize, so it is re-applied from layoutIfNeeded. Every step is guarded; if the hierarchy differs the
    /// buttons simply stay where AppKit puts them.
    private func centerTrafficLights() {
        guard let close = standardWindowButton(.closeButton),
              let titlebar = close.superview,
              let container = titlebar.superview,
              let frameView = container.superview else { return }
        let h = ProviderSwitcherBar.height
        let containerFrame = NSRect(x: 0, y: frameView.bounds.height - h, width: frameView.bounds.width, height: h)
        if container.frame != containerFrame { container.frame = containerFrame }
        let titlebarFrame = container.bounds
        if titlebar.frame != titlebarFrame { titlebar.frame = titlebarFrame }
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let b = standardWindowButton(type) else { continue }
            let y = ((h - b.frame.height) / 2).rounded()
            if b.frame.origin.y != y { b.setFrameOrigin(NSPoint(x: b.frame.origin.x, y: y)) }
        }
    }

    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        centerTrafficLights()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// When true the panel floats above fullscreen apps (status-bar level + 1).
    var floatAboveFullscreen: Bool = false {
        didSet { level = floatAboveFullscreen ? Self.aboveFullscreenLevel : .floating }
    }

    static let aboveFullscreenLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)

    /// Handles app-level commands (Cmd+R, Cmd+1..9, ...). Set by the controller.
    var commandHandler: (@MainActor (OverlayCommand) -> Void)?

    /// Esc is NOT intercepted in sendEvent (that would break IME cancel, page menus, stop-generation, ...).
    /// Unhandled Esc travels up the responder chain and ends up here.
    override func cancelOperation(_ sender: Any?) {
        if let onDismiss { onDismiss() } else { orderOut(nil) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        if KeyEquivalents.handleEdit(event, from: self) { return true }
        // User-recordable in-overlay shortcuts (New Chat, Toggle Pin) win over the fixed mapping below.
        if let command = ShortcutManager.inOverlayCommand(for: event), let commandHandler {
            if !event.isARepeat { commandHandler(command) }
            return true
        }
        if KeyEquivalents.flags(event).subtracting(.shift) == .command,
           let command = command(for: event), let commandHandler {
            // Key repeat is swallowed for app commands (holding Cmd+R must not reload 30x/s).
            if !event.isARepeat { commandHandler(command) }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func command(for event: NSEvent) -> OverlayCommand? {
        let f = KeyEquivalents.flags(event)
        guard let key = KeyEquivalents.key(for: event) else { return nil }
        if f == [.command, .shift] {
            return (key == "+" || key == "=") ? .zoomIn : nil   // Cmd+Shift+= arrives as "+" (or "=" via key code)
        }
        guard f == .command else { return nil }
        switch key {
        case "r": return .reload
        case "=", "+": return .zoomIn
        case "-": return .zoomOut
        case "0": return .zoomReset
        case "[": return .back
        case "]": return .forward
        case "w": return .hide
        case ",": return .openSettings
        case "l": return .focusPromptBar
        case "1", "2", "3", "4", "5", "6", "7", "8", "9":
            return Int(key).map { .switchProvider($0 - 1) }
        default: return nil
        }
    }

    /// Hosts `view` as the content view, clipped to a 16pt continuous corner radius.
    func setRoundedContent(_ view: NSView, cornerRadius: CGFloat = 16) {
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        contentView = view
        invalidateShadow()
    }
}

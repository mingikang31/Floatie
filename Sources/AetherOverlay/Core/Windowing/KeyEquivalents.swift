import AppKit
import Carbon.HIToolbox

/// App-level commands triggered from keyboard shortcuts or the header bar.
enum OverlayCommand {
    case reload, newChat
    case zoomIn, zoomOut, zoomReset
    case back, forward
    case switchProvider(Int)
    case togglePin
    case hide
    case openSettings
    case openInBrowser
    case togglePromptBar      // header button: show (and focus) or hide the prompt bar
    case focusPromptBar       // Cmd+L: show+focus; hide again if it is already focused
    case captureScreen
    case pasteClipboard
}

/// The LSUIElement app has no main menu, so Edit shortcuts are routed by hand through the responder chain.
@MainActor
enum KeyEquivalents {
    /// Modifier flags relevant to shortcuts (drops numericPad / capsLock / function).
    static func flags(_ event: NSEvent) -> NSEvent.ModifierFlags {
        event.modifierFlags.intersection([.command, .shift, .option, .control])
    }

    /// Key identity for shortcut matching. Any printable ASCII character the layout actually typed wins (so
    /// Dvorak / QWERTZ / AZERTY shortcuts follow what is printed on the key; callers match it against their
    /// table or ignore it). Only when the typed character is empty or non-ASCII (non-Latin layouts, dead
    /// keys) does the physical ANSI key code decide.
    nonisolated static func key(for event: NSEvent) -> String? {
        if let c = event.charactersIgnoringModifiers?.lowercased(), c.unicodeScalars.count == 1,
           let u = c.unicodeScalars.first, u.isASCII, u.value >= 0x20, u.value < 0x7F {
            // AZERTY-style layouts type punctuation (& é " ' ( ...) on the number row even with Command held:
            // the physical digit key wins whenever the typed character is not itself a letter or digit.
            let isLetterOrDigit = (0x30...0x39).contains(u.value) || (0x61...0x7A).contains(u.value)
            if !isLetterOrDigit, let d = numberRow[Int(event.keyCode)] { return d }
            return c
        }
        return keyCodeTable[Int(event.keyCode)]
    }

    nonisolated private static let numberRow: [Int: String] = [
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
        kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9"
    ]

    nonisolated private static let keyCodeTable: [Int: String] = [
        kVK_ANSI_C: "c", kVK_ANSI_V: "v", kVK_ANSI_X: "x", kVK_ANSI_A: "a", kVK_ANSI_Z: "z",
        kVK_ANSI_R: "r", kVK_ANSI_N: "n", kVK_ANSI_P: "p", kVK_ANSI_W: "w", kVK_ANSI_L: "l",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
        kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]", kVK_ANSI_Equal: "=",
        kVK_ANSI_Minus: "-", kVK_ANSI_Comma: ","
    ]

    /// Handles Cmd+X/C/V/A/Z and Cmd+Shift+Z. Returns true if an action was dispatched.
    static func handleEdit(_ event: NSEvent, from sender: Any?) -> Bool {
        guard event.type == .keyDown else { return false }
        let f = flags(event)
        guard let key = key(for: event) else { return false }
        let selector: Selector
        if f == .command {
            switch key {
            case "x": selector = #selector(NSText.cut(_:))
            case "c": selector = #selector(NSText.copy(_:))
            case "v": selector = #selector(NSText.paste(_:))
            case "a": selector = #selector(NSText.selectAll(_:))
            case "z": selector = Selector(("undo:"))
            default: return false
            }
        } else if f == [.command, .shift], key == "z" {
            selector = Selector(("redo:"))
        } else {
            return false
        }
        return NSApp.sendAction(selector, to: nil, from: sender)
    }
}

/// Plain window used for OAuth / window.open popups. Gets the same Edit shortcuts as the panel, plus Cmd+W.
@MainActor
final class PopupWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if KeyEquivalents.handleEdit(event, from: self) { return true }
        if event.type == .keyDown, KeyEquivalents.flags(event) == .command,
           KeyEquivalents.key(for: event) == "w" {
            if !event.isARepeat { performClose(nil) }   // holding Cmd+W must not close several windows
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

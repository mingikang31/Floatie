import AppKit

/// Persists overlay window frames per display (screen number + resolution).
@MainActor
final class WindowFrameStore {
    private let defaults: UserDefaults
    private let keyPrefix = "overlay.frame."

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func key(for screen: NSScreen) -> String {
        let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        let size = screen.frame.size
        return "\(keyPrefix)\(number)-\(Int(size.width))x\(Int(size.height))"
    }

    func save(_ frame: NSRect, for screen: NSScreen) {
        defaults.set(NSStringFromRect(frame), forKey: key(for: screen))
    }

    /// Returns a saved frame clamped fully inside the screen's visible frame
    /// (shrunk if larger than the screen, then shifted inside).
    func frame(for screen: NSScreen) -> NSRect? {
        guard let s = defaults.string(forKey: key(for: screen)) else { return nil }
        let rect = NSRectFromString(s)
        guard rect.width > 0, rect.height > 0 else { return nil }
        return Self.clamp(rect, into: screen.visibleFrame)
    }

    static func clamp(_ rect: NSRect, into vf: NSRect) -> NSRect {
        var r = rect
        r.size.width = min(r.width, vf.width)
        r.size.height = min(r.height, vf.height)
        r.origin.x = min(max(r.origin.x, vf.minX), vf.maxX - r.width)
        r.origin.y = min(max(r.origin.y, vf.minY), vf.maxY - r.height)
        return r
    }
}

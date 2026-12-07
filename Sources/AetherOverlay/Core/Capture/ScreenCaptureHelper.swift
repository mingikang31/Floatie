import AppKit

/// Interactive screen-region capture into the pasteboard via `/usr/sbin/screencapture -i -c`.
///
/// Permissions: the first time this runs macOS shows its Screen Recording permission prompt (attributed to
/// the app). Until it is granted the capture may contain only the desktop wallpaper / no other windows.
@MainActor
enum ScreenCaptureHelper {
    enum Outcome: Sendable {
        case captured   // pasteboard changed and now holds an image
        case cancelled  // user pressed Esc (pasteboard untouched)
        case failed     // could not launch screencapture
    }

    /// The caller must have hidden the overlay already. Suspends until the user finishes or cancels.
    static func captureRegion() async -> Outcome {
        let pasteboard = NSPasteboard.general
        let before = pasteboard.changeCount
        guard await runScreencapture() else { return .failed }
        guard pasteboard.changeCount != before,
              pasteboard.canReadObject(forClasses: [NSImage.self], options: nil) else { return .cancelled }
        return .captured
    }

    /// Runs the tool off the main actor and resumes when the process terminates.
    private nonisolated static func runScreencapture() async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-i", "-c"]   // interactive selection, to clipboard
            process.terminationHandler = { _ in continuation.resume(returning: true) }
            do {
                try process.run()
            } catch {
                NSLog("AetherOverlay: could not launch screencapture: \(error)")
                continuation.resume(returning: false)
            }
        }
    }
}

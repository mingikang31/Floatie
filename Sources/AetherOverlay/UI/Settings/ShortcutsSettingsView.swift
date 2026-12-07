import SwiftUI
import KeyboardShortcuts

@MainActor
struct ShortcutsSettingsView: View {
    @ObservedObject var store: ProviderStore

    private static let fixed: [(String, String)] = [
        ("⌘1 – ⌘9", "Switch to visible provider 1–9 (follows the order in Providers)"),
        ("⌘R", "Reload"),
        ("⌘[  ⌘]", "Back / Forward"),
        ("⌘=  ⌘−  ⌘0", "Zoom in / out / actual size"),
        ("⌘L", "Show / focus the Quick Prompt Bar"),
        ("⌘W", "Hide the overlay (closes a popup window)"),
        ("⌘,", "Settings"),
        ("Esc", "Dismiss the overlay (when the page doesn't use it)")
    ]

    var body: some View {
        Form {
            Section("Global Hotkeys") {
                KeyboardShortcuts.Recorder("Toggle Floating Overlay:", name: .toggleOverlay)
                KeyboardShortcuts.Recorder("Summon & Capture Screen Selection:", name: .captureScreen)
                KeyboardShortcuts.Recorder("Quick Ask:", name: .quickAsk)
            }
            Section {
                // These are matched inside the overlay only; the recorder registers a system hotkey as a side
                // effect of storing the shortcut, which is removed again right away.
                KeyboardShortcuts.Recorder("New Chat:", name: .newChat) { _ in ShortcutManager.disableInOverlayHotkeys() }
                KeyboardShortcuts.Recorder("Toggle Pin / Auto-Dismiss:", name: .togglePin) { _ in ShortcutManager.disableInOverlayHotkeys() }
                Button("Restore Defaults (⌘N, ⌘P)") {
                    KeyboardShortcuts.reset(ShortcutManager.inOverlayNames)
                    ShortcutManager.disableInOverlayHotkeys()
                }
                .controlSize(.small)
            } header: {
                Text("In-Overlay Shortcuts")
            } footer: {
                Text("Active only while the overlay is focused. Need Command or Control.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                if store.visibleProviders.isEmpty {
                    Text(store.providers.isEmpty ? "No providers." : "All providers are hidden.").foregroundStyle(.secondary)
                }
                ForEach(store.visibleProviders) { provider in
                    KeyboardShortcuts.Recorder(provider.name + ":", name: ProviderHotkeys.name(for: provider.id))
                }
            } header: {
                Text("Direct-Summon Hotkeys (optional, global)")
            } footer: {
                let hidden = store.providers.count - store.visibleProviders.count
                VStack(alignment: .leading, spacing: 2) {
                    Text("Shows the overlay and switches to that provider.")
                    if hidden > 0 {
                        Text("\(hidden) hidden provider\(hidden == 1 ? "" : "s") not listed; their hotkeys are inactive but remembered.")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Section("Fixed Shortcuts in the Overlay") {
                ForEach(Self.fixed, id: \.0) { item in
                    LabeledContent(item.0) { Text(item.1).foregroundStyle(.secondary).font(.caption) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

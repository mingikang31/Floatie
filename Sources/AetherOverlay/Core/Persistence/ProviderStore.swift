import Foundation
import SwiftUI

/// Minimal JSON persistence of the provider list and current selection.
@MainActor
final class ProviderStore: ObservableObject {
    private struct Payload: Codable {
        var providers: [AIProvider]
        var selectedID: UUID?
    }

    @Published private(set) var providers: [AIProvider]
    @Published var selectedID: UUID? {
        didSet { if oldValue != selectedID { save() } }
    }

    private let fileURL: URL
    /// Set when an unreadable providers file could not be moved aside; `save()` then refuses to overwrite it
    /// for the rest of the session so the user's data is never destroyed.
    private var saveBlocked = false
    /// True when providers.json existed but couldn't be decoded, so the list is the preset fallback rather than
    /// the user's real list. Cleanup that depends on the "real" provider set (e.g. pruning per-provider
    /// shortcuts) must be skipped in that case.
    private(set) var isFallbackAfterReadError = false

    init(fileURL: URL? = nil) {
        let url = fileURL ?? Self.defaultFileURL()
        self.fileURL = url
        let result = Self.load(from: url)
        isFallbackAfterReadError = result.unreadable
        if result.backupFailed {
            saveBlocked = true
            NSLog("AetherOverlay: providers.json is unreadable and could not be backed up; saving is disabled this session")
        }
        if let payload = result.payload {
            providers = payload.providers
            // A successfully decoded empty list is valid (the user removed every provider).
            let visible = payload.providers.filter { !$0.isHidden }
            // Never restore onto a hidden provider.
            selectedID = visible.contains { $0.id == payload.selectedID } ? payload.selectedID : visible.first?.id
        } else {
            providers = PresetProviders.all
            selectedID = PresetProviders.all[0].id
        }
    }

    /// payload is nil when there is no file, or when it is unreadable (in which case it is moved aside first
    /// so a later `save()` cannot destroy the user's data; `backupFailed` reports a failed move).
    private static func load(from url: URL) -> (payload: Payload?, backupFailed: Bool, unreadable: Bool) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (nil, false, false) }
        do {
            let data = try Data(contentsOf: url)
            return (try JSONDecoder().decode(Payload.self, from: data), false, false)
        } catch {
            NSLog("AetherOverlay: failed to read providers.json (\(error)); backing it up and using presets")
            return (nil, !backUp(url), true)
        }
    }

    @discardableResult
    private static func backUp(_ url: URL) -> Bool {
        let fm = FileManager.default
        var dest = url.appendingPathExtension("bak")
        if fm.fileExists(atPath: dest.path) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyyMMdd-HHmmss"
            dest = url.appendingPathExtension("\(f.string(from: Date())).bak")
        }
        do {
            try fm.moveItem(at: url, to: dest)
            NSLog("AetherOverlay: moved bad providers file to \(dest.path)")
            return true
        } catch {
            NSLog("AetherOverlay: could not back up providers file: \(error)")
            return false
        }
    }

    /// Single source of truth for everything the overlay presents or switches to (list order).
    var visibleProviders: [AIProvider] { providers.filter { !$0.isHidden } }

    /// The selected provider, always a visible one (falls back to the first visible; nil when all are hidden).
    var selectedProvider: AIProvider? {
        let visible = visibleProviders
        return visible.first { $0.id == selectedID } ?? visible.first
    }

    func setHidden(_ hidden: Bool, for id: UUID) {
        guard var p = providers.first(where: { $0.id == id }), p.isHidden != hidden else { return }
        p.isHidden = hidden
        update(p)
    }

    /// Replaces the list. Saves exactly once: through `selectedID`'s observer when the selection had to change,
    /// otherwise directly.
    func setProviders(_ new: [AIProvider]) {
        providers = new
        let visible = new.filter { !$0.isHidden }
        let fixed = visible.contains(where: { $0.id == selectedID }) ? selectedID : visible.first?.id
        if fixed != selectedID {
            selectedID = fixed   // didSet saves
        } else {
            save()
        }
    }

    func add(_ provider: AIProvider) { setProviders(providers + [provider]) }

    func update(_ provider: AIProvider) {
        guard let i = providers.firstIndex(where: { $0.id == provider.id }) else { return }
        var list = providers
        list[i] = provider
        setProviders(list)
    }

    func remove(id: UUID) { setProviders(providers.filter { $0.id != id }) }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        var list = providers
        list.move(fromOffsets: source, toOffset: destination)
        setProviders(list)
    }

    func save() {
        guard !saveBlocked else {
            NSLog("AetherOverlay: save skipped (unreadable providers.json could not be backed up)")
            return
        }
        let payload = Payload(providers: providers, selectedID: selectedID)
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(payload).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("AetherOverlay: failed to save providers: \(error)")
        }
    }

    private static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AetherOverlay", isDirectory: true).appendingPathComponent("providers.json")
    }
}

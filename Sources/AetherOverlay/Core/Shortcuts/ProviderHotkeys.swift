import AppKit
import Combine
import KeyboardShortcuts

/// Optional global "summon + switch to provider X" hotkeys. One dynamic `KeyboardShortcuts.Name`
/// ("provider-<uuid>") per provider; listeners are added / cancelled as the provider list changes.
@MainActor
final class ProviderHotkeys {
    static func name(for id: UUID) -> KeyboardShortcuts.Name {
        KeyboardShortcuts.Name("provider-\(id.uuidString)")
    }

    private let onSummon: @MainActor (UUID) -> Void
    private var listeners: [UUID: Task<Void, Never>] = [:]
    private var cancellable: AnyCancellable?

    init(store: ProviderStore, onSummon: @escaping @MainActor (UUID) -> Void) {
        self.onSummon = onSummon
        // Skip pruning when the provider list is only the preset fallback for an unreadable providers.json:
        // the user's real providers (and their shortcuts) still exist in the backed-up file.
        if !store.isFallbackAfterReadError {
            Self.pruneOrphanedShortcuts(keeping: Set(store.providers.map(\.id)))
        }
        sync(with: store.providers)
        cancellable = store.$providers.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] list in
            MainActor.assumeIsolated { self?.sync(with: list) }
        }
    }

    /// Drops stored "provider-<uuid>" shortcut entries of providers that no longer exist. KeyboardShortcuts
    /// persists them in UserDefaults as "KeyboardShortcuts_<name>".
    private static func pruneOrphanedShortcuts(keeping ids: Set<UUID>) {
        let prefix = "KeyboardShortcuts_provider-"
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            guard let id = UUID(uuidString: String(key.dropFirst(prefix.count))), !ids.contains(id) else { continue }
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private func sync(with providers: [AIProvider]) {
        let ids = Set(providers.map(\.id))
        let visibleIDs = Set(providers.filter { !$0.isHidden }.map(\.id))
        // Removed providers: stop listening and forget the stored shortcut (this also unregisters it).
        for (id, task) in listeners where !ids.contains(id) {
            task.cancel()
            listeners[id] = nil
            KeyboardShortcuts.setShortcut(nil, for: Self.name(for: id))
        }
        // Hidden providers: stop listening, but keep the stored shortcut so un-hiding restores it. Cancelling
        // the listener already unregisters the Carbon hotkey. KeyboardShortcuts.disable() is deliberately
        // not called: it unregisters by key combo, so it would also kill a visible provider's or a global
        // hotkey that happens to use the same combo.
        for id in ids.subtracting(visibleIDs) {
            listeners.removeValue(forKey: id)?.cancel()
        }
        for id in visibleIDs where listeners[id] == nil {
            let name = Self.name(for: id)
            KeyboardShortcuts.enable(name)
            listeners[id] = Task { @MainActor [weak self] in
                // Ending / cancelling the async sequence unregisters the listener.
                for await _ in KeyboardShortcuts.events(.keyUp, for: name) {
                    self?.onSummon(id)
                }
            }
        }
    }
}

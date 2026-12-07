import WebKit

/// Hands out one `WKWebsiteDataStore` per profile identifier (cached), or the shared default store.
@MainActor
final class ProfileDataStoreFactory {
    static let shared = ProfileDataStoreFactory()

    private var stores: [UUID: WKWebsiteDataStore] = [:]

    func dataStore(for provider: AIProvider) -> WKWebsiteDataStore {
        guard provider.isolatedProfile else { return .default() }
        if let existing = stores[provider.profileID] { return existing }
        let store = WKWebsiteDataStore(forIdentifier: provider.profileID)
        stores[provider.profileID] = store
        return store
    }

    /// Forgets the cached store for a profile (needed before `WKWebsiteDataStore.remove(forIdentifier:)`, which
    /// fails while anything still uses the store).
    func dropStore(profileID: UUID) {
        stores[profileID] = nil
    }

    func dropAll() {
        stores.removeAll()
    }
}

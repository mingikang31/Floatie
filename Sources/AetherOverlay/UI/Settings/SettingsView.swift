import SwiftUI

/// 4-tab Settings UI, hosted by `SettingsWindowController` (only ever created after the app delegate built
/// the `DependencyContainer`, so the "Starting…" fallback is not expected to be visible).
@MainActor
struct SettingsView: View {
    static let size = CGSize(width: 620, height: 460)

    private let explicitContainer: DependencyContainer?

    init(container: DependencyContainer? = nil) {
        self.explicitContainer = container
    }

    var body: some View {
        Group {
            if let container = explicitContainer ?? DependencyContainer.current {
                TabView {
                    GeneralSettingsView(settings: container.settings)
                        .tabItem { Label("General", systemImage: "gearshape") }
                    ProvidersSettingsView(store: container.store, manager: container.manager)
                        .tabItem { Label("Providers", systemImage: "square.stack.3d.up") }
                    ShortcutsSettingsView(store: container.store)
                        .tabItem { Label("Shortcuts", systemImage: "keyboard") }
                    AdvancedSettingsView(settings: container.settings, manager: container.manager)
                        .tabItem { Label("Advanced", systemImage: "wrench.and.screwdriver") }
                }
            } else {
                ProgressView("Starting…")
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

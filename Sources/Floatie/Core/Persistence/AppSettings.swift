import AppKit
import Combine

enum WindowPositionMode: String, CaseIterable, Identifiable {
    case remember, center
    var id: String { rawValue }
    var title: String { self == .remember ? "Remember Last Position & Size" : "Center on Active Screen" }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum PromptBarPosition: String, CaseIterable, Identifiable {
    case top, bottom
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// Central observable settings model backed by UserDefaults. Everything here applies live: the overlay
/// controller, prompt bar, app delegate and web manager subscribe to the individual publishers.
///
/// Pre-existing keys are reused as-is (`overlay.isPinned`, `quickPrompt.visible`, `quickPrompt.position`);
/// the pin state is the single source of truth for "Sticky vs. Auto-hide" (sticky == pinned).
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private enum Key {
        static let pinned = "overlay.isPinned"
        static let floatAboveFullscreen = "overlay.floatAboveFullscreen"
        static let promptVisible = "quickPrompt.visible"
        static let promptPosition = "quickPrompt.position"
        static let menuBarIcon = "settings.showMenuBarIcon"
        static let dockIcon = "settings.showDockIcon"
        static let positionMode = "settings.positionMode"
        static let opacity = "settings.opacity"
        static let appearance = "settings.appearance"
        static let userAgent = "advanced.customUserAgent"
        static let suspendMinutes = "advanced.suspendMinutes"
        static let maxLoadedProviders = "advanced.maxLoadedProviders"
    }

    static let minOpacity = 0.85
    static let suspendChoices = [0, 15, 30]
    /// 0 = no limit. Each loaded chat site costs several hundred MB in its own WebKit process.
    static let maxLoadedChoices = [1, 2, 3, 0]
    static let defaultMaxLoadedProviders = 2

    private let defaults: UserDefaults

    /// Pinned (sticky, default) = stays open when focus moves elsewhere; false = hides when it resigns key.
    @Published var isPinned: Bool { didSet { defaults.set(isPinned, forKey: Key.pinned) } }
    @Published var floatAboveFullscreen: Bool { didSet { defaults.set(floatAboveFullscreen, forKey: Key.floatAboveFullscreen) } }
    /// Doubles as the "default visibility": the header toggle and the setting are the same persisted state.
    @Published var promptBarVisible: Bool { didSet { defaults.set(promptBarVisible, forKey: Key.promptVisible) } }
    @Published var promptBarPosition: PromptBarPosition { didSet { defaults.set(promptBarPosition.rawValue, forKey: Key.promptPosition) } }
    @Published var showMenuBarIcon: Bool { didSet { defaults.set(showMenuBarIcon, forKey: Key.menuBarIcon) } }
    @Published var showDockIcon: Bool { didSet { defaults.set(showDockIcon, forKey: Key.dockIcon) } }
    @Published var positionMode: WindowPositionMode { didSet { defaults.set(positionMode.rawValue, forKey: Key.positionMode) } }
    @Published var opacity: Double {
        didSet {
            let clamped = min(max(opacity, Self.minOpacity), 1)
            if clamped != opacity { opacity = clamped }
            defaults.set(clamped, forKey: Key.opacity)
        }
    }
    @Published var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) } }
    /// Empty = default Safari-like string.
    @Published var customUserAgent: String { didSet { defaults.set(customUserAgent, forKey: Key.userAgent) } }
    /// 0 = never; otherwise idle minutes before an inactive provider web view is unloaded.
    @Published var suspendMinutes: Int { didSet { defaults.set(suspendMinutes, forKey: Key.suspendMinutes) } }
    /// Most provider pages kept loaded at once, the active one included; 0 = no limit.
    @Published var maxLoadedProviders: Int { didSet { defaults.set(maxLoadedProviders, forKey: Key.maxLoadedProviders) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isPinned = defaults.object(forKey: Key.pinned) as? Bool ?? true
        floatAboveFullscreen = defaults.object(forKey: Key.floatAboveFullscreen) as? Bool ?? false
        promptBarVisible = defaults.object(forKey: Key.promptVisible) as? Bool ?? false
        promptBarPosition = defaults.string(forKey: Key.promptPosition).flatMap(PromptBarPosition.init(rawValue:)) ?? .bottom
        showMenuBarIcon = defaults.object(forKey: Key.menuBarIcon) as? Bool ?? true
        showDockIcon = defaults.object(forKey: Key.dockIcon) as? Bool ?? false
        positionMode = defaults.string(forKey: Key.positionMode).flatMap(WindowPositionMode.init(rawValue:)) ?? .remember
        let o = defaults.object(forKey: Key.opacity) as? Double ?? 1
        opacity = min(max(o, Self.minOpacity), 1)
        appearance = defaults.string(forKey: Key.appearance).flatMap(AppearanceMode.init(rawValue:)) ?? .system
        customUserAgent = defaults.string(forKey: Key.userAgent) ?? ""
        let m = defaults.object(forKey: Key.suspendMinutes) as? Int ?? 0
        suspendMinutes = Self.suspendChoices.contains(m) ? m : 0
        let l = defaults.object(forKey: Key.maxLoadedProviders) as? Int ?? Self.defaultMaxLoadedProviders
        maxLoadedProviders = Self.maxLoadedChoices.contains(l) ? l : Self.defaultMaxLoadedProviders
    }
}

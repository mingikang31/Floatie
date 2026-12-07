import Foundation

struct AIProvider: Codable, Identifiable, Sendable, Hashable {
    var id: UUID
    var name: String
    var startURL: URL
    var newChatURL: URL?
    /// SF Symbol name or an emoji.
    var icon: String
    /// Identifier passed to `WKWebsiteDataStore(forIdentifier:)`.
    var profileID: UUID
    /// When false the shared default data store is used.
    var isolatedProfile: Bool
    /// Optional per-provider shortcut name (resolved by a later phase).
    var shortcut: String?
    /// Hosts (exact or dot-suffix) whose pages stay in the provider view. nil = derived (see HostPolicy).
    /// Optional, so providers.json files written before this field existed still decode.
    var allowedHosts: [String]?
    /// Hidden providers keep their data but are left out of the switcher bar, ⌘1-9 and global hotkeys.
    /// Decoded with a default so providers.json files written before this field existed still load.
    var isHidden: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        startURL = try c.decode(URL.self, forKey: .startURL)
        newChatURL = try c.decodeIfPresent(URL.self, forKey: .newChatURL)
        icon = try c.decode(String.self, forKey: .icon)
        profileID = try c.decode(UUID.self, forKey: .profileID)
        isolatedProfile = try c.decode(Bool.self, forKey: .isolatedProfile)
        shortcut = try c.decodeIfPresent(String.self, forKey: .shortcut)
        allowedHosts = try c.decodeIfPresent([String].self, forKey: .allowedHosts)
        isHidden = try c.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
    }

    init(
        id: UUID = UUID(),
        name: String,
        startURL: URL,
        newChatURL: URL? = nil,
        icon: String = "globe",
        profileID: UUID = UUID(),
        isolatedProfile: Bool = true,
        shortcut: String? = nil,
        allowedHosts: [String]? = nil,
        isHidden: Bool = false
    ) {
        self.id = id
        self.name = name
        self.startURL = startURL
        self.newChatURL = newChatURL
        self.icon = icon
        self.profileID = profileID
        self.isolatedProfile = isolatedProfile
        self.shortcut = shortcut
        self.allowedHosts = allowedHosts
        self.isHidden = isHidden
    }
}

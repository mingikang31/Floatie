import Foundation

/// App identity read from Info.plist, so renaming the app only means editing Resources/Info.plist
/// (plus the SwiftPM target name). See "Renaming the app" in README.md.
enum AppInfo {
    nonisolated static let name: String =
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
        ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
        ?? "Floatie"

    nonisolated static let bundleID: String = Bundle.main.bundleIdentifier ?? "io.github.mingikang31.floatie"
}

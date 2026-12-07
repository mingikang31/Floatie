// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AetherOverlay",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "1.10.0")
    ],
    targets: [
        .executableTarget(
            name: "AetherOverlay",
            dependencies: [.product(name: "KeyboardShortcuts", package: "KeyboardShortcuts")],
            path: "Sources/AetherOverlay"
        )
    ],
    swiftLanguageModes: [.v6]
)

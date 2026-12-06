// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Cubby",
    platforms: [.macOS("26.0")],
    dependencies: [
        // Self-updating (appcast + EdDSA-signed updates). Pinned; build.sh bundles and signs the framework.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .executableTarget(name: "Cubby", dependencies: [.product(name: "Sparkle", package: "Sparkle")], path: "Sources/Cubby")
    ],
    swiftLanguageModes: [.v5]
)

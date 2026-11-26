// swift-tools-version: 5.9
// Swift 5 language mode on purpose, as Negs does: one @MainActor model instead of strict concurrency.
import PackageDescription

let package = Package(
    name: "FilmBridge",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "FilmBridge"),
        .testTarget(name: "FilmBridgeTests", dependencies: ["FilmBridge"], resources: [.copy("Fixtures")]),
    ]
)

// swift-tools-version: 5.9
import PackageDescription

// Use the same local-package boundary as StarPlayer, not the build tree.
let package = Package(
    name: "PlaybackSmoke",
    platforms: [.macOS(.v10_15)],
    dependencies: [.package(name: "CFFmpeg", path: "../../dist")],
    targets: [
        .executableTarget(name: "PlaybackSmoke", dependencies: [
            .product(name: "CFFmpeg", package: "CFFmpeg")
        ])
    ]
)

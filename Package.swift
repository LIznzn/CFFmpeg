// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let libraries = [
    "libavcodec", "libavfilter", "libavformat", "libavutil", "libswresample", "libswscale", "libavdevice",
    "libass", "libfreetype", "libfribidi", "libharfbuzz", "libunibreak",
    "libcurl", "libssl", "libcrypto", "libsmb2",
]

let package = Package(
    name: "CFFmpeg",
    platforms: [
        .macOS(.v10_15),
        .iOS(.v15),
        .tvOS(.v17),
    ],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other packages.
        .library(
            name: "CFFmpeg",
            targets: ["CFFmpeg"]),
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "CFFmpeg",
            dependencies: libraries.map { .target(name: $0) },
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("CoreFoundation"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreText"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Security"),
                .linkedFramework("CoreServices"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("AudioToolbox"),
                .linkedLibrary("c++"),
                .linkedLibrary("bz2"),
                .linkedLibrary("z"),
                .linkedLibrary("lzma"),
                .linkedLibrary("iconv"),
                .linkedLibrary("hvf"), // FreeType 2.15 Apple HVF driver (runtime availability checked)
            ]),
    ] + libraries.map { .binaryTarget(name: $0, path: "Frameworks/\($0).xcframework") }
)

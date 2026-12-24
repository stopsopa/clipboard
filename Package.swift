// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Clipboard",
    platforms: [.macOS("15.4")],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1"),
        // Google's libwebp, built from source. macOS reads WebP but cannot write it.
        .package(url: "https://github.com/SDWebImage/libwebp-Xcode.git", from: "1.6.0"),
    ],
    targets: [
        .target(
            name: "ClipboardCore",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "libwebp", package: "libwebp-Xcode"),
            ]
        ),
        .executableTarget(name: "ClipboardApp", dependencies: ["ClipboardCore"]),
        .testTarget(name: "ClipboardCoreTests", dependencies: ["ClipboardCore"]),
        // The parts of the app which are plain calculation (no window, no clipboard, no keyboard hook).
        .testTarget(name: "ClipboardAppTests", dependencies: ["ClipboardApp", "ClipboardCore"]),
    ],
    swiftLanguageModes: [.v5]
)

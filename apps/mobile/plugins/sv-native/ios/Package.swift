// swift-tools-version:6.2
// FilePath: apps/mobile/plugins/sv-native/ios/Package.swift
// Built by the plugin's build script (swift-rs) into the app's Rust library. SvShared is also
// compiled straight into the keyboard and widget targets (see gen/apple/project.yml). EngineCore,
// CTinyASR and SpeechEngine/Speech are links to the desktop engine's folders: the speech models are
// one copy of code, without the helper's macOS parts.
import PackageDescription

let package = Package(
    name: "tauri-plugin-sv-native",
    // Built for iOS only; Xcode 26 also holds the macOS minimum against FluidAudio's.
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "tauri-plugin-sv-native", type: .static, targets: ["tauri-plugin-sv-native"])
    ],
    dependencies: [
        .package(name: "Tauri", path: "../.tauri/tauri-api"),
        // The version engine/Package.swift pins. No traits: its text normaliser, a second Rust
        // runtime of 8 MB, is for speech synthesis.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.17.4", traits: []),
    ],
    targets: [
        .target(name: "SvShared", path: "Sources/SvShared"),
        .target(name: "EngineCore", path: "Sources/EngineCore", swiftSettings: [.swiftLanguageMode(.v6)]),
        // The library itself is linked by the plugin's build script.
        .systemLibrary(name: "CTinyASR", path: "Sources/CTinyASR"),
        .target(
            name: "SpeechEngine",
            dependencies: ["EngineCore", "CTinyASR", .product(name: "FluidAudio", package: "FluidAudio")],
            path: "Sources/SpeechEngine",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "tauri-plugin-sv-native",
            dependencies: [.byName(name: "Tauri"), "SvShared", "SpeechEngine"],
            path: "Sources/SvNative"
        ),
        .testTarget(name: "SvSharedTests", dependencies: ["SvShared"], path: "Tests/SvSharedTests"),
    ],
    swiftLanguageModes: [.v5]
)

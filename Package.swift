// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "JebsVoiceControlAI",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "JebsVoiceControlAI", targets: ["JebsVoiceControlAI"]),
        .library(name: "VoiceControlCore", targets: ["VoiceControlCore"]),
    ],
    targets: [
        // Pure logic: parser, safety rules, engine. No AppKit, no permissions, fully testable.
        .target(name: "VoiceControlCore"),
        // The menu bar app.
        .executableTarget(
            name: "JebsVoiceControlAI",
            dependencies: ["VoiceControlCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "VoiceControlCoreTests", dependencies: ["VoiceControlCore"]),
    ]
)

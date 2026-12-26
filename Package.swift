// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Glowcap",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "KeyboardKit"),
        .executableTarget(name: "Glowcap", dependencies: ["KeyboardKit"]),
        .executableTarget(name: "kbctl", dependencies: ["KeyboardKit"]),
        .testTarget(name: "KeyboardKitTests", dependencies: ["KeyboardKit"]),
        .testTarget(name: "GlowcapTests", dependencies: ["Glowcap", "KeyboardKit"]),
    ],
    swiftLanguageModes: [.v5]
)

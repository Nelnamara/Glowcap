// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PaintDeck",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "KeyboardKit"),
        .executableTarget(name: "PaintDeck", dependencies: ["KeyboardKit"]),
        .executableTarget(name: "kbctl", dependencies: ["KeyboardKit"]),
        .testTarget(name: "KeyboardKitTests", dependencies: ["KeyboardKit"]),
        .testTarget(name: "PaintDeckTests", dependencies: ["PaintDeck", "KeyboardKit"]),
    ],
    swiftLanguageModes: [.v5]
)

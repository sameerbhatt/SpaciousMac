// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SpaciousMac",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "SpaciousMac", targets: ["SpaciousMac"]),
        .library(name: "SpaciousCore", targets: ["SpaciousCore"]),
    ],
    targets: [
        // Scanning, size tree, chart layout. No UI, fully unit-tested.
        .target(name: "SpaciousCore"),
        // The SwiftUI app.
        .executableTarget(name: "SpaciousMac", dependencies: ["SpaciousCore"]),
        // Command-line scan for checking accuracy and speed.
        .executableTarget(name: "spacious-scan", dependencies: ["SpaciousCore"]),
        .testTarget(name: "SpaciousCoreTests", dependencies: ["SpaciousCore"]),
    ]
)

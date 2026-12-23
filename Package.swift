// swift-tools-version: 6.0
import PackageDescription

var targets: [Target] = [
    // Decides what to do about a stopped conversation. No files, processes or clock in here.
    .target(name: "RefillCore"),
    // Everything that knows how Codex works: its logs, its commands, its protocol.
    .target(name: "CodexAgent", dependencies: ["RefillCore"]),
    // Command line for development and the end-to-end tests. Not part of the app.
    .executableTarget(name: "refillctl", dependencies: ["RefillCore", "CodexAgent"]),
    .testTarget(name: "RefillCoreTests", dependencies: ["RefillCore"]),
    .testTarget(name: "CodexAgentTests", dependencies: ["CodexAgent"]),
]

// The app itself needs AppKit and SwiftUI. Everything above also builds and tests on Linux.
#if os(macOS)
targets.append(.executableTarget(name: "refiLLMe", dependencies: ["RefillCore", "CodexAgent"]))
#endif

let package = Package(
    name: "refiLLMe",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: targets
)

// swift-tools-version: 6.0
import PackageDescription

var targets: [Target] = [
    // Decides what to do about a stopped conversation. No files, processes or clock in here.
    .target(name: "RefillCore"),
    // Carries the decisions out: saves, asks, sends, keeps time.
    .target(name: "RefillRuntime", dependencies: ["RefillCore"]),
    // What the icon, the panel and the notifications say.
    .target(name: "RefillPanel", dependencies: ["RefillCore", "RefillRuntime"]),
    // Everything that knows how Codex works: its logs, its commands, its protocol.
    .target(name: "CodexAgent", dependencies: ["RefillCore"]),
    // Command line for development and the end-to-end tests. Not part of the app.
    .executableTarget(name: "refillctl", dependencies: ["RefillCore", "RefillRuntime", "CodexAgent"]),
    .testTarget(name: "RefillCoreTests", dependencies: ["RefillCore"]),
    .testTarget(name: "RefillRuntimeTests", dependencies: ["RefillRuntime"]),
    .testTarget(name: "RefillPanelTests", dependencies: ["RefillPanel"]),
    .testTarget(name: "CodexAgentTests", dependencies: ["CodexAgent"]),
]

// The app itself needs AppKit and SwiftUI. Everything above also builds and tests on Linux.
#if os(macOS)
targets.append(.executableTarget(name: "refiLLMe", dependencies: ["RefillCore", "RefillRuntime", "RefillPanel", "CodexAgent"]))
#endif

let package = Package(
    name: "refiLLMe",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: targets
)

import AppKit
import CodexAgent

/// The Codex desktop app on this Mac.
@MainActor
enum CodexApp {
    /// It is called ChatGPT or Codex, depending on its age, but it has always had this identifier.
    static let bundleID = "com.openai.codex"

    static func paths() -> [String] {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID).map(\.path) + CodexCommand.usualApps
    }

    static func open(_ url: URL, isInBackground: Bool) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = !isInBackground
        configuration.addsToRecentItems = false
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration)
        } else {
            NSWorkspace.shared.open(url, configuration: configuration)
        }
    }
}

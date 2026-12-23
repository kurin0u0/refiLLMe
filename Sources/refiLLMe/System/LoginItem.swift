import Foundation
import ServiceManagement

/// Whether macOS opens refiLLMe after login. macOS remembers it, so it is not in the settings file.
@MainActor
enum LoginItem {
    enum Status {
        case on
        case off
        /// The user has to switch it on in System Settings.
        case needsApproval
        case impossible
    }

    static var status: Status {
        // An app opened where it was downloaded to runs from a hidden copy, which is gone after the next login.
        if Bundle.main.bundlePath.contains("/AppTranslocation/") { return .impossible }
        return switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        case .notRegistered, .notFound: .off
        @unknown default: .off
        }
    }

    /// Look at `status` to see what came of it.
    static func set(_ isOn: Bool) {
        if isOn { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
    }

    static func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

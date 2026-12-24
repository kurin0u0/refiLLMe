import Foundation

/// Keeps the Mac from falling asleep by itself. The screen may still turn off, and closing the lid still works.
@MainActor
final class KeepAwake {
    /// Without this, macOS slows down an app that shows no window, and a stop would be noticed late.
    private let attention = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Looks out for conversations that stop at their limit"
    )
    private var activity: (any NSObjectProtocol)?

    var isOn: Bool {
        get { activity != nil }
        set {
            guard newValue != isOn else { return }
            if let activity {
                ProcessInfo.processInfo.endActivity(activity)
                self.activity = nil
            } else {
                activity = ProcessInfo.processInfo.beginActivity(
                    options: .userInitiated, reason: "A conversation waits for its limit to reset, or has just been continued"
                )
            }
        }
    }
}

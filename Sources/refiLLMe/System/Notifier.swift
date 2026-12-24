import AppKit
import RefillCore
import RefillPanel
import UserNotifications

/// Shows notifications and passes on what is pressed in them.
@MainActor
final class Notifier: NSObject {
    enum Permission {
        case notAsked
        case allowed
        case refused
        /// macOS turns some apps without a signature away. Script Editor then speaks for us, without buttons.
        case borrowed
    }

    enum Press {
        case button(RowButton, StopID, conversation: String)
        case settings
    }

    private let center = UNUserNotificationCenter.current()
    private let texts: Texts
    private let pressed: (Press) -> Void
    private var isTurnedAway = false

    init(texts: Texts, pressed: @escaping (Press) -> Void) {
        self.texts = texts
        self.pressed = pressed
        super.init()
        center.delegate = self
        // One category for every set of buttons a notification can have.
        center.setNotificationCategories(Set(RowButton.allCases.map { button in
            UNNotificationCategory(
                identifier: button.rawValue,
                actions: [UNNotificationAction(identifier: button.rawValue, title: button.title(texts), options: button == .open ? .foreground : [])],
                intentIdentifiers: []
            )
        }))
    }

    // MARK: - Permission

    /// The first time, this waits until the user has answered.
    func ask() async {
        do {
            try await Self.request()
        } catch {
            // A refusal is an error too, but then macOS remembers it.
            isTurnedAway = await Self.status() == .notDetermined
        }
    }

    func permission() async -> Permission {
        if isTurnedAway { return .borrowed }
        return switch await Self.status() {
        case .notDetermined: .notAsked
        case .denied: .refused
        default: .allowed
        }
    }

    private nonisolated static func request() async throws {
        _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    private nonisolated static func status() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    static func openSystemSettings() {
        let page = "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")"
        if let url = URL(string: page) { NSWorkspace.shared.open(url) }
    }

    // MARK: - Showing

    /// - Parameter stop: What it is about. Without one, a click leads to the settings.
    func show(_ text: NoticeText, about stop: QuotaStop?) {
        guard !isTurnedAway else { return showWithoutButtons(text) }
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.subtitle = text.subtitle
        content.body = text.body
        content.sound = .default
        content.categoryIdentifier = text.button?.rawValue ?? ""
        if let stop {
            content.userInfo = ["agent": stop.id.agent.rawValue, "turn": stop.id.turn, "conversation": stop.conversation]
        }
        // News about the same stop takes the place of what was said before.
        let identifier = stop.map { "\($0.id.agent.rawValue).\($0.id.turn)" } ?? "settings"
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil)) { @Sendable [weak self] error in
            guard error != nil else { return }
            Task { await self?.showUnlessRefused(text) }
        }
    }

    /// Something important must not get lost just because the user has not answered yet, or because macOS turns us away.
    private func showUnlessRefused(_ text: NoticeText) async {
        if await Self.status() == .notDetermined { showWithoutButtons(text) }
    }

    private func showWithoutButtons(_ text: NoticeText) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        // As arguments, so that no name can become part of the script.
        process.arguments = [
            "-e", "on run argv", "-e", "display notification (item 3 of argv) with title (item 1 of argv) subtitle (item 2 of argv)", "-e", "end run",
            "--", text.title, text.subtitle, text.body,
        ]
        try? process.run()
    }

    private func press(_ press: Press) { pressed(press) }
}

extension Notifier: UNUserNotificationCenterDelegate {
    /// Also while the panel is open.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier != UNNotificationDismissActionIdentifier else { return }
        let info = response.notification.request.content.userInfo
        guard let agent = (info["agent"] as? String).flatMap(Agent.init), let turn = info["turn"] as? String,
              let conversation = info["conversation"] as? String
        else { return await press(.settings) }
        // A click on the notification itself opens the conversation.
        let button = RowButton(rawValue: response.actionIdentifier) ?? .open
        await press(.button(button, StopID(agent: agent, turn: turn), conversation: conversation))
    }
}

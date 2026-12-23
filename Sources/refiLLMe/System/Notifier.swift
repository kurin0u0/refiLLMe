import RefillCore
import RefillPanel
import UserNotifications

/// Shows notifications and passes on what is pressed in them.
@MainActor
final class Notifier: NSObject {
    private let center = UNUserNotificationCenter.current()
    private let texts: Texts
    private let pressed: (RowButton, StopID, _ conversation: String) -> Void
    /// macOS turns some apps without a signature away. Script Editor then speaks for us, without buttons.
    private var isTurnedAway = false

    init(texts: Texts, pressed: @escaping (RowButton, StopID, _ conversation: String) -> Void) {
        self.texts = texts
        self.pressed = pressed
    }

    func start() async {
        center.delegate = self
        // One category for every set of buttons a notification can have.
        let sets = RowButton.allCases.map { [$0] }
        center.setNotificationCategories(Set(sets.map { buttons in
            UNNotificationCategory(
                identifier: Self.category(buttons),
                actions: buttons.map { UNNotificationAction(identifier: $0.rawValue, title: $0.title(texts), options: $0 == .open ? .foreground : []) },
                intentIdentifiers: []
            )
        }))
        do {
            try await Self.askForPermission()
        } catch {
            isTurnedAway = true
        }
    }

    /// Waits until the user has answered, the first time.
    private nonisolated static func askForPermission() async throws {
        _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func show(_ text: NoticeText, about stop: QuotaStop) {
        guard !isTurnedAway else { return showWithoutButtons(text) }
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.subtitle = text.subtitle
        content.body = text.body
        content.sound = .default
        content.categoryIdentifier = Self.category(text.buttons)
        content.userInfo = ["agent": stop.id.agent.rawValue, "turn": stop.id.turn, "conversation": stop.conversation]
        // News about the same stop takes the place of what was said before.
        center.add(UNNotificationRequest(identifier: "\(stop.id.agent.rawValue).\(stop.id.turn)", content: content, trigger: nil))
    }

    private static func category(_ buttons: [RowButton]) -> String { buttons.map(\.rawValue).joined(separator: "+") }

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
}

extension Notifier: UNUserNotificationCenterDelegate {
    /// Also while the panel is open.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let agent = (info["agent"] as? String).flatMap(Agent.init), let turn = info["turn"] as? String,
              let conversation = info["conversation"] as? String, response.actionIdentifier != UNNotificationDismissActionIdentifier
        else { return }
        // A click on the notification itself opens the conversation.
        let button = RowButton(rawValue: response.actionIdentifier) ?? .open
        await press(button, StopID(agent: agent, turn: turn), conversation)
    }

    private func press(_ button: RowButton, _ id: StopID, _ conversation: String) { pressed(button, id, conversation) }
}

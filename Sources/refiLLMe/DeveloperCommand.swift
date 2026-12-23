import Foundation
import ServiceManagement
import UserNotifications

/// Hidden switches used by the checks in GitHub Actions. They do nothing to Codex.
enum DeveloperCommand {
    /// `--probe <file>`: tries notifications and the login item, then writes down what macOS allowed.
    case probe(output: URL)

    init?(arguments: [String]) {
        guard let flag = arguments.firstIndex(of: "--probe"), arguments.indices.contains(flag + 1) else { return nil }
        self = .probe(output: URL(fileURLWithPath: arguments[flag + 1]))
    }

    func run() async {
        switch self {
        case .probe(let output):
            var report = ["bundle": Bundle.main.bundleIdentifier ?? "none"]
            report["language"] = Bundle.main.preferredLocalizations.first
            report.merge(await probeNotifications()) { _, new in new }
            report.merge(probeLoginItem()) { _, new in new }
            let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try? data?.write(to: output)
        }
    }

    private func probeNotifications() async -> [String: String] {
        let center = UNUserNotificationCenter.current()
        // Nobody clicks the question on a build machine, so do not wait for the answer.
        let question = Task { () -> String in
            do {
                return try await center.requestAuthorization(options: [.alert, .sound]) ? "allowed" : "refused"
            } catch {
                return "error: \((error as NSError).domain) \((error as NSError).code)"
            }
        }
        let waiting = Task {
            try? await Task.sleep(for: .seconds(8))
            question.cancel()
        }
        let status = await firstResult(of: question, orAfter: .seconds(8))
        waiting.cancel()
        let settings = await center.notificationSettings()
        return [
            "notifications.request": status ?? "asking",
            "notifications.status": String(settings.authorizationStatus.rawValue),
        ]
    }

    private func firstResult(of task: Task<String, Never>, orAfter limit: Duration) async -> String? {
        await withTaskGroup(of: String?.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func probeLoginItem() -> [String: String] {
        let service = SMAppService.mainApp
        var report = ["login.before": String(service.status.rawValue)]
        do {
            try service.register()
            report["login.register"] = "ok"
        } catch {
            report["login.register"] = "error: \((error as NSError).domain) \((error as NSError).code)"
        }
        report["login.after"] = String(service.status.rawValue)
        do {
            try service.unregister()
            report["login.unregister"] = "ok"
        } catch {
            report["login.unregister"] = "error: \((error as NSError).domain) \((error as NSError).code)"
        }
        return report
    }
}

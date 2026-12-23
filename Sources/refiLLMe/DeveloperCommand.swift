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
        let (answers, answer) = AsyncStream.makeStream(of: String.self)
        Task {
            do {
                let center = UNUserNotificationCenter.current()
                answer.yield(try await center.requestAuthorization(options: [.alert, .sound]) ? "allowed" : "refused")
            } catch {
                answer.yield("error: \((error as NSError).domain) \((error as NSError).code)")
            }
        }
        // Nobody clicks the question on a build machine, so do not wait for ever.
        Task {
            try? await Task.sleep(for: .seconds(8))
            answer.yield("asking")
        }
        let first = await answers.first { _ in true }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return [
            "notifications.request": first ?? "none",
            "notifications.status": String(settings.authorizationStatus.rawValue),
        ]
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

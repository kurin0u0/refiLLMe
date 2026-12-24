import Foundation
import ServiceManagement
import UserNotifications

/// Hidden switches used by the checks in GitHub Actions. They do nothing to Codex.
enum DeveloperCommand {
    /// `--probe <file>`: tries notifications and the login item, then writes down what macOS allowed.
    case probe(output: URL)
    /// `--gallery <folder>`: draws the interface with made-up conversations into `panels.png`, `windows.png` and `tests.png`.
    case gallery(output: URL)
    /// `--demo`: the real icon with the panel open, showing made-up conversations for half a minute.
    case demo

    init?(arguments: [String]) {
        func file(after flag: String) -> URL? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
            return URL(fileURLWithPath: arguments[index + 1])
        }
        if let output = file(after: "--probe") {
            self = .probe(output: output)
        } else if let output = file(after: "--gallery") {
            self = .gallery(output: output)
        } else if arguments.contains("--demo") {
            self = .demo
        } else {
            return nil
        }
    }

    @MainActor
    func run() async {
        switch self {
        case .gallery(let output):
            await Gallery.draw(to: output)
        case .demo:
            let snapshot = Gallery.busy(in: Bundle.main.preferredLocalizations.first ?? "en")
            let item = StatusItem(model: AppModel(texts: .current, snapshot: snapshot, health: Gallery.healthy))
            try? await Task.sleep(for: .seconds(1))
            item.toggle()
            try? await Task.sleep(for: .seconds(30))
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

import AppKit
import RefillCore
import RefillPanel
import RefillRuntime

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var statusItem: StatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let command = DeveloperCommand(arguments: CommandLine.arguments) {
            Task {
                await command.run()
                NSApp.terminate(nil)
            }
            return
        }
        let model = AppModel(texts: .current)
        self.model = model
        statusItem = StatusItem(model: model)
        Task {
            do {
                try await model.start(folder: .applicationSupportDirectory.appending(path: AppInfo.name, directoryHint: .isDirectory))
            } catch {
                // Another copy is running, or the list belongs to a newer version. Either way this one must not touch it.
                NSApp.terminate(nil)
            }
        }
    }
}

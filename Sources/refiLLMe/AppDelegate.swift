import AppKit
import RefillCore
import RefillPanel
import RefillRuntime

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var statusItem: StatusItem?
    private var setup: AppWindow?
    private var settings: AppWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Questions show it. Otherwise macOS gets it from its icon service and waits for the answer. On a Mac with
        // macOS 26 none came for minutes, and all the while nothing in the app moved.
        NSApp.applicationIconImage = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:))
        if let command = DeveloperCommand(arguments: CommandLine.arguments) {
            Task {
                await command.run()
                NSApp.terminate(nil)
            }
            return
        }
        let model = AppModel(texts: .current)
        model.showSettings = { [weak self] in self?.showSettings() }
        do {
            try model.load(from: .applicationSupportDirectory.appending(path: AppInfo.name, directoryHint: .isDirectory))
        } catch {
            // Another copy is running, or the list belongs to a newer version. Either way this one must not touch it.
            return NSApp.terminate(nil)
        }
        self.model = model
        statusItem = StatusItem(model: model)
        NSApp.mainMenu = MainMenu.make(model.texts, settings: #selector(showSettings))
        Task {
            await model.start()
            if model.settings.setUpAt == nil { showSettings() }
        }
    }

    /// Opened once more in the Finder, for example because the icon is hidden behind the notch.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        // When the user logs out or shuts down, macOS does not wait for long, and they know what they are doing.
        let isEndOfSession = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
        if !isEndOfSession, let question = QuitQuestion(model.snapshot, texts: model.texts), !ask(question) { return .terminateCancel }
        Task {
            let leftover = await model.prepareToQuit(within: .seconds(isEndOfSession ? 5 : 20))
            let quits = isEndOfSession || leftover.map { ask(QuitQuestion($0, texts: model.texts)) } ?? true
            if !quits { model.send(.setQuitting(false)) }
            sender.reply(toApplicationShouldTerminate: quits)
        }
        return .terminateLater
    }

    private func ask(_ question: QuitQuestion) -> Bool {
        let alert = NSAlert()
        alert.messageText = question.title
        alert.informativeText = question.text
        alert.addButton(withTitle: question.quit)
        alert.addButton(withTitle: question.stay)
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Back from System Settings or Terminal, where something may have changed.
    func applicationDidBecomeActive(_ notification: Notification) {
        guard let model, setup?.isVisible == true || settings?.isVisible == true else { return }
        Task { await model.lookAround() }
    }

    @objc private func showSettings() {
        guard let model else { return }
        Task { await model.lookAround() }
        if model.settings.setUpAt == nil {
            let window = setup ?? AppWindow(title: AppInfo.name, SetupView(model: model) { [weak self] in
                self?.setup?.close()
                self?.setup = nil
            })
            setup = window
            window.show()
        } else {
            let window = settings ?? AppWindow(title: model.texts(.settingsTitle), SettingsView(model: model))
            settings = window
            window.show()
        }
    }
}

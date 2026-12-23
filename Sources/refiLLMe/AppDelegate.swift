import AppKit
import RefillCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let command = DeveloperCommand(arguments: CommandLine.arguments) {
            Task {
                await command.run()
                NSApp.terminate(nil)
            }
            return
        }
        showStatusItem()
    }

    private func showStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "cup.and.saucer", accessibilityDescription: AppInfo.name)
        let menu = NSMenu()
        menu.addItem(
            withTitle: NSLocalizedString("menu.quit", comment: "Quits the app"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        item.menu = menu
        statusItem = item
    }
}

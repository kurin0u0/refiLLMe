import AppKit
import RefillPanel

/// Never on screen, because an app without a Dock icon has no menu bar. It makes ⌘C, ⌘W, ⌘, and ⌘Q work in the windows.
@MainActor
enum MainMenu {
    static func make(_ texts: Texts, settings: Selector) -> NSMenu {
        let app = NSMenu()
        app.addItem(withTitle: texts(.settings), action: settings, keyEquivalent: ",")
        app.addItem(withTitle: texts(.quit), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu()
        edit.addItem(withTitle: texts(.copy), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu()
        window.addItem(withTitle: "", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let menu = NSMenu()
        for submenu in [app, edit, window] {
            let item = NSMenuItem()
            item.submenu = submenu
            menu.addItem(item)
        }
        return menu
    }
}

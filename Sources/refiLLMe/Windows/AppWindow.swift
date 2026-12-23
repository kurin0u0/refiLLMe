import AppKit
import SwiftUI

/// A window that is as large as what is in it, and can be shown again after it was closed.
@MainActor
final class AppWindow {
    private let window: NSWindow

    init(title: String, _ content: some View) {
        let host = NSHostingController(rootView: content)
        host.sizingOptions = .preferredContentSize
        window = NSWindow(contentViewController: host)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .moveToActiveSpace
    }

    var isVisible: Bool { window.isVisible }

    func show() {
        if !window.isVisible { window.center() }
        // refiLLMe is never in front by itself, because it only lives in the menu bar.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func close() { window.close() }
}

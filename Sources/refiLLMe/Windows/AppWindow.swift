import AppKit
import SwiftUI

/// A window that is as large as what is in it, and can be shown again after it was closed.
@MainActor
final class AppWindow: NSObject, NSWindowDelegate {
    /// What fits on the screen besides the title bar.
    static var highestContent: CGFloat { (NSScreen.main?.visibleFrame.height ?? 800) - 32 }

    private let window: NSWindow
    /// It takes on its size only once it is on the screen, and until then just its corner would be in the middle.
    private var isOpening = false

    init(title: String, _ content: some View) {
        let host = NSHostingController(rootView: content)
        host.sizingOptions = .preferredContentSize
        window = NSWindow(contentViewController: host)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .moveToActiveSpace
        super.init()
        window.delegate = self
    }

    var isVisible: Bool { window.isVisible }

    func show() {
        if !window.isVisible {
            isOpening = true
            window.center()
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                self?.isOpening = false
            }
        }
        // refiLLMe is never in front by itself, because it only lives in the menu bar.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func close() { window.close() }

    /// Windows grow downwards. Never behind the Dock, though, because the button to go on is at the bottom.
    func windowDidResize(_ notification: Notification) {
        if isOpening { window.center() }
        guard let area = window.screen?.visibleFrame, window.frame.minY < area.minY else { return }
        window.setFrameTopLeftPoint(NSPoint(x: window.frame.minX, y: min(area.maxY, area.minY + window.frame.height)))
    }
}

extension View {
    /// As high as what is in it, and scrolls when there is not enough room for that. For a `Form`, which can do both.
    func scrollsIfNeeded() -> some View {
        ViewThatFits(in: .vertical) {
            fixedSize(horizontal: false, vertical: true)
            self
        }
    }
}

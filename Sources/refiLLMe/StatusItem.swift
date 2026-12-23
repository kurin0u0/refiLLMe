import AppKit
import RefillPanel
import SwiftUI

/// The cup in the menu bar, with the panel under it.
@MainActor
final class StatusItem: NSObject {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()

    init(model: AppModel) {
        self.model = model
        super.init()
        let panel = NSHostingController(rootView: PanelView(model: model) { [popover] in popover.performClose(nil) })
        panel.sizingOptions = .preferredContentSize
        popover.contentViewController = panel
        popover.behavior = .transient
        popover.animates = false
        item.button?.target = self
        item.button?.action = #selector(toggle)
        follow()
    }

    @objc func toggle() {
        guard let button = item.button else { return }
        if popover.isShown { return popover.performClose(nil) }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Without this the panel would not get key presses, because the app has no window of its own.
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Draws the icon now and whenever something it shows has changed.
    private func follow() {
        let content = withObservationTracking {
            PanelContent(model.snapshot, health: model.health, now: Date(), texts: model.texts)
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        item.button?.image = MenuBarIcon.image(content.icon)
        item.button?.appearsDisabled = content.isPaused
        item.button?.toolTip = content.summary
        item.button?.setAccessibilityLabel(content.summary)
    }
}

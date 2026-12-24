import AppKit
import RefillPanel
import SwiftUI

/// The cup in the menu bar, with the panel under it.
@MainActor
final class StatusItem: NSObject {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    /// Lies behind the panel. Only the arrow is still seen of it, which would be grey otherwise.
    private let backdrop = NSBox()

    init(model: AppModel) {
        self.model = model
        super.init()
        let panel = NSHostingController(rootView: PanelView(model: model) { [popover] in popover.performClose(nil) })
        panel.sizingOptions = .preferredContentSize
        popover.contentViewController = panel
        popover.behavior = .transient
        popover.animates = false
        backdrop.boxType = .custom
        backdrop.titlePosition = .noTitle
        backdrop.borderWidth = 0
        backdrop.autoresizingMask = [.width, .height]
        backdrop.setAccessibilityElement(false)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        follow()
    }

    @objc func toggle() {
        guard let button = item.button else { return }
        if popover.isShown { return popover.performClose(nil) }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        colourArrow()
        // Without this the panel would not get key presses, because the app has no window of its own.
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Like the top of the panel. `hasFullSizeContent` is meant for this, but on macOS 15 it puts the panel in the wrong place.
    private func colourArrow() {
        guard let panel = popover.contentViewController?.view, let frame = panel.superview else { return }
        backdrop.fillColor = NSColor(model.settings.showsCharacters ? Palette.wall : Palette.plank)
        backdrop.frame = frame.bounds
        frame.addSubview(backdrop, positioned: .below, relativeTo: panel)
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

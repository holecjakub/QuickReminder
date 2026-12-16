import AppKit
import Testing
@testable import QuickReminderCore

/// The panel's popovers (list picker, Set Date, Location) overlap the panel, so they must sit on a
/// higher window level: on the panel's own level the order is up to the system, and the list picker
/// ended up behind the panel. The windows here are never shown.
@MainActor
struct PanelPopoverLevelTests {
    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    @Test func popoverIsRaisedAboveThePanel() {
        let panel = NotchWindow(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        let popover = makeWindow()
        popover.level = panel.level   // what AppKit gives a popover's window when it is attached
        PanelController.raise(popover, above: panel)
        #expect(popover.level.rawValue > panel.level.rawValue)
    }

    @Test func alreadyHigherWindowKeepsItsLevel() {
        let panel = NotchWindow(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        let popover = makeWindow()
        let higher = NSWindow.Level(rawValue: panel.level.rawValue + 5)
        popover.level = higher
        PanelController.raise(popover, above: panel)
        #expect(popover.level == higher)
    }
}

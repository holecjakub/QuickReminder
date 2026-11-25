import AppKit
import SwiftUI

/// Placed in a popover's content: registers the window that content lands in with the panel,
/// so a click or key change inside the popover never counts as leaving the panel. Explicit,
/// instead of guessing popover windows from AppKit's private class names.
struct PanelOwnedWindowMarker: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { MarkerView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class MarkerView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { PanelController.shared.registerOwnedWindow(window) }
        }
    }
}

extension View {
    /// Marks this popover content's window as part of the panel (`PanelOwnedWindowMarker`).
    func ownedByPanel() -> some View {
        background(PanelOwnedWindowMarker().frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

import AppKit
import SwiftUI

/// A borderless, always-on-top panel that can take keyboard focus without
/// activating the app or stealing focus from the user's current Space.
final class FloatingPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .floating
        // canJoinAllSpaces and moveToActiveSpace are mutually exclusive — setting
        // both makes AppKit throw and the window is never created.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        // No window chrome at all — the glass bubbles are the only thing drawn,
        // so the desktop shows through everywhere else.
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false  // each bubble carries its own shadow
        hidesOnDeactivate = false
        animationBehavior = .utilityWindow
        minSize = NSSize(width: 360, height: 380)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc closes the panel.
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

/// Panel actions the SwiftUI content can trigger without holding a reference to
/// the AppKit controller. Wired up once by the app delegate.
@MainActor
enum PanelActions {
    static var hide: () -> Void = {}
}

/// Owns the panel and its show/hide behaviour.
@MainActor
final class PanelController {
    private let panel: FloatingPanel

    init<Content: View>(@ViewBuilder content: () -> Content) {
        panel = FloatingPanel(contentRect: PanelController.defaultFrame())

        let hosting = NSHostingView(rootView: content())
        hosting.frame = panel.contentLayoutRect
        panel.contentView = hosting
        panel.setFrameAutosaveName("ClaudeBroPanel")
    }

    var isVisible: Bool { panel.isVisible }

    /// Settings: float above everything, or behave like a normal window.
    func setAlwaysOnTop(_ enabled: Bool) {
        panel.level = enabled ? .floating : .normal
    }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        panel.setFrameOrigin(panel.frame.origin)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func hide() { panel.orderOut(nil) }

    /// Snaps the panel back to the top-right corner (e.g. from the menu bar).
    func resetToCorner() {
        panel.setFrame(PanelController.defaultFrame(), display: true, animate: true)
    }

    // Top-right corner, just under the menu bar. The user can drag it anywhere
    // afterwards; `setFrameAutosaveName` remembers where they left it.
    fileprivate static func defaultFrame() -> NSRect {
        let width: CGFloat = 510, height: CGFloat = 640
        let margin: CGFloat = 16
        guard let screen = NSScreen.main else {
            return NSRect(x: 200, y: 200, width: width, height: height)
        }
        let visible = screen.visibleFrame
        return NSRect(
            x: visible.maxX - width - margin,
            y: visible.maxY - height - margin,
            width: width,
            height: height
        )
    }
}

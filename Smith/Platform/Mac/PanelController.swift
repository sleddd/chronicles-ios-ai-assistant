#if os(macOS)
import AppKit
import SwiftUI
import SmithCore

/// The floating, borderless glass panel (about 420 × 640) opened by the hotkey or the menu bar orb.
@MainActor
final class PanelController {
    static let shared = PanelController()
    private var panel: NSPanel?

    func toggle<Content: View>(@ViewBuilder content: () -> Content) {
        if let panel, panel.isVisible { panel.orderOut(nil); return }
        show(content: content)
    }

    func show<Content: View>(@ViewBuilder content: () -> Content) {
        if panel == nil {
            let newPanel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 640),
                                   styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable],
                                   backing: .buffered, defer: false)
            newPanel.titleVisibility = .hidden
            newPanel.titlebarAppearsTransparent = true
            newPanel.isMovableByWindowBackground = true
            newPanel.isFloatingPanel = true
            newPanel.level = .floating
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            newPanel.backgroundColor = .clear
            newPanel.isOpaque = false
            newPanel.hasShadow = true
            newPanel.standardWindowButton(.miniaturizeButton)?.isHidden = true
            newPanel.standardWindowButton(.zoomButton)?.isHidden = true
            panel = newPanel
        }
        guard let panel else { return }
        let host = NSHostingView(rootView: content().clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous)))
        panel.contentView = host
        if let screen = NSScreen.main {
            let visibleFrame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: visibleFrame.maxX - 440, y: visibleFrame.maxY - 660))
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func hide() { panel?.orderOut(nil) }
}

#endif

#if os(macOS)
import AppKit
import SwiftUI
import SmithCore

/// The floating, borderless glass panel (`panelSize`) opened by the hotkey or the menu bar orb.
@MainActor
final class PanelController {
    static let shared = PanelController()
    /// The panel's size (PanelView is drawn at it too).
    static let panelSize = CGSize(width: 420, height: 640)
    /// The gap between the panel and the screen's top and right edges.
    static let screenEdgeMargin: CGFloat = 20
    static let cornerRadius: CGFloat = 28
    private var panel: NSPanel?

    func toggle<Content: View>(@ViewBuilder content: () -> Content) {
        if let panel, panel.isVisible { panel.orderOut(nil); return }
        show(content: content)
    }

    func show<Content: View>(@ViewBuilder content: () -> Content) {
        if panel == nil {
            let newPanel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.panelSize),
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
        let host = NSHostingView(rootView: content().clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)))
        panel.contentView = host
        if let screen = NSScreen.main {
            let visibleFrame = screen.visibleFrame
            // The top right corner, just in from the edges
            panel.setFrameOrigin(NSPoint(x: visibleFrame.maxX - Self.panelSize.width - Self.screenEdgeMargin,
                                         y: visibleFrame.maxY - Self.panelSize.height - Self.screenEdgeMargin))
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func hide() { panel?.orderOut(nil) }
}

#endif

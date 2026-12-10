#if os(macOS)
import AppKit
import SwiftUI
import SmithCore

/// Just the orb, floating in the corner, for a "Hey Sam": no panel, and the app in front
/// keeps its focus. It shows what Sam is doing, and goes once Sam has been quiet a while.
@MainActor
final class OrbPanelController {
    static let shared = OrbPanelController()
    private var panel: NSPanel?
    static let side: CGFloat = 150

    func show(_ app: AppModel) {
        if panel == nil {
            let newPanel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.side, height: Self.side),
                                   styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            newPanel.isFloatingPanel = true
            newPanel.level = .floating
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            newPanel.backgroundColor = .clear
            newPanel.isOpaque = false
            newPanel.hasShadow = false
            newPanel.isMovableByWindowBackground = true
            newPanel.becomesKeyOnlyIfNeeded = true
            panel = newPanel
        }
        guard let panel else { return }
        panel.contentView = NSHostingView(rootView: FloatingOrb().environment(app))
        if let screen = NSScreen.main {
            let visibleFrame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: visibleFrame.maxX - Self.side - 16, y: visibleFrame.maxY - Self.side - 8))
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.4
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                // Shown again meanwhile: it stays
                guard let panel = self?.panel, panel.alphaValue == 0 else { return }
                panel.orderOut(nil)
            }
        })
    }

    var isShowing: Bool { panel?.isVisible == true && (panel?.alphaValue ?? 0) > 0 }
}

/// The orb for the floating panel: a click talks, a right-click opens Sam or hides it.
/// Once Sam has been idle for `quietFor` seconds, it fades away.
struct FloatingOrb: View {
    @Environment(AppModel.self) private var app
    static let quietFor: TimeInterval = 5

    var body: some View {
        TalkOrb(size: 112)
            .frame(width: OrbPanelController.side, height: OrbPanelController.side)
            .contextMenu {
                Button("Open \(app.store.settings.name)") {
                    OrbPanelController.shared.hide()
                    PanelController.shared.show { PanelView().environment(app) }
                }
                Button("Hide") { OrbPanelController.shared.hide() }
            }
            .task {
                var quietSince = Date()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    let busy = app.voice.state != .idle || app.brain.isThinking
                    if busy { quietSince = Date() }
                    else if Date().timeIntervalSince(quietSince) > Self.quietFor {
                        OrbPanelController.shared.hide()
                        return
                    }
                }
            }
    }
}

#endif

import SwiftUI
import SmithCore

#if os(macOS)
/// The floating panel: the same home screen, compact.
struct PanelView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        Group {
            if app.chronicles.isLocked { LockView(compact: true) }
            else if app.safety.isChecking { CheckingView() }
            else if app.safety.needsConsent { ConsentView() }
            else { HomeView(compact: true) }
        }
            .frame(width: PanelController.panelSize.width, height: PanelController.panelSize.height)
    }
}

struct MenuBarContent: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Talk to \(app.store.settings.name)  ⌥Space") {
            PanelController.shared.show { PanelView().environment(app) }
            app.listenOnce()
        }
        if AppModel.briefingAvailable {
            Button("Morning briefing") {
                PanelController.shared.show { PanelView().environment(app) }
                app.morningBriefing()
            }
        }
        Button("Open window") { openWindow(id: "main"); NSApp.activate() }
        if app.chronicles.isUnlocked { Button("Lock \(app.store.settings.name) (sign out of Chronicles)") { app.chronicles.lock() } }
        if app.chronicles.state == .notSetUp {
            Button("Connect to Chronicles…") { openWindow(id: "main"); NSApp.activate(); app.chronicles.beginSetup() }
        }
        Divider()
        Button("Import Chronicles export…") { openWindow(id: "main"); NSApp.activate(); NotificationCenter.default.post(name: .smithImport, object: nil) }
        if app.chronicles.isUnlocked { Button("Sync with Chronicles") { Task { await app.chronicles.refresh() } } }
        if app.store.settings.macWakeWord {
            Button("Pause \"\(WakeWordListener.phrase)\" for 1 hour") { WakeWordListener.shared.pause() }
        }
        Divider()
        Button("Quit Smith") { NSApp.terminate(nil) }
    }
}
#endif

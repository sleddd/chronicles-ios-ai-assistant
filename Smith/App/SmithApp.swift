import SwiftUI
import SmithCore

#if os(macOS)
/// Mac start-up runs at launch, whether or not the main window is open
/// (Smith often lives in the menu bar with its window closed).
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in await SmithApp.macStartup() }
    }
    func applicationWillTerminate(_ notification: Notification) {
        // Quitting locks: the key leaves memory with the process. (With quick unlock on, the
        // session itself stays for Touch ID; without it, Chronicles is asked to end it, and
        // if that request doesn't get out before the process ends, the session idles out there.)
        MainActor.assumeIsolated { AppModel.shared.chronicles.lock() }
    }
}
#endif

@main
struct SmithApp: App {
    @State private var app = AppModel.shared
    @Environment(\.scenePhase) private var phase
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif

    init() { FontRegistry.registerWorkSans() }

    var body: some Scene {
        #if os(macOS)
        Window("Smith", id: "main") {
            RootView().environment(app)
                .frame(minWidth: 520, minHeight: 680)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Import Chronicles Export…") { NotificationCenter.default.post(name: .smithImport, object: nil) }
                    .keyboardShortcut("i")
            }
        }

        MenuBarExtra(isInserted: Binding(get: { app.store.settings.showMenuBarIcon }, set: { shown in app.store.updateLocalSettings { $0.showMenuBarIcon = shown } })) {
            MenuBarContent().environment(app)
        } label: {
            Image(systemName: "circle.circle")
        }
        .menuBarExtraStyle(.menu)
        #else
        WindowGroup {
            RootView().environment(app)
        }
        #endif
    }

    #if os(macOS)
    @MainActor static func macStartup() async {
        let app = AppModel.shared
        #if DEBUG
        DebugSnapshot.runIfRequested()
        #endif
        // Waking from sleep: the lock timer is checked at once (its loop may not have run yet)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppModel.shared.chronicles.checkAutoLock() }
        }
        HotKey.shared.action = { PanelController.shared.toggle { PanelView().environment(AppModel.shared) } }
        HotKey.shared.register()
        WakeWatcher.shared.onFirstWakeOfDay = {
            let app = AppModel.shared
            // Locked: no panel and no Touch ID prompt on every wake; the briefing waits for an unlock
            guard AppModel.briefingAvailable, app.chronicles.isUnlocked else { return false }
            guard app.store.settings.greetOnWake, app.store.settings.lastGreetingDay != Day.key() else { return false }
            // The small panel is for when Smith is tucked away in the menu bar. Already in
            // front (they just unlocked it in its window): the briefing shows there, once.
            if !NSApp.isActive { PanelController.shared.show { PanelView().environment(app) } }
            app.morningBriefing()
            return true
        }
        WakeWatcher.shared.start { AppModel.shared.store.settings.lastGreetingDay }
        WakeWordListener.shared.onWake = { after in
            let app = AppModel.shared
            // Ready to talk: just the orb in the corner. Locked, or something to answer first
            // (the safety check, consent): the panel, which shows it; what was said is not sent
            let ready = app.chronicles.isUnlocked && !app.safety.isChecking && !app.safety.needsConsent
            if ready { OrbPanelController.shared.show(app) } else { PanelController.shared.show { PanelView().environment(app) } }
            if ready {
                // A conversation by voice: after each reply Sam listens again by itself
                app.handsFree = true
                if after.count > 3 { app.typedSpoken(after) } else { app.listenOnce() }
            }
            Task {
                // Listening for the wake word again as soon as the conversation is over (not
                // while Sam listens or talks: one microphone)
                try? await Task.sleep(for: .seconds(1.5))
                while app.handsFree || app.voice.state != .idle || app.brain.isThinking { try? await Task.sleep(for: .seconds(0.5)) }
                if app.store.settings.macWakeWord { WakeWordListener.shared.start() }
            }
        }
        // One microphone: the wake word lets go of it while Smith listens or speaks
        app.voice.onBusyChanged = { busy in
            if busy { WakeWordListener.shared.hold() } else { WakeWordListener.shared.release() }
        }
        if app.store.settings.macWakeWord { WakeWordListener.shared.start() }
    }
    #endif
}

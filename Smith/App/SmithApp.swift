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

        MenuBarExtra {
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

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if app.chronicles.isLocked { LockView() }
            else if app.safety.isChecking { CheckingView() }
            else if app.safety.needsConsent { ConsentView() }
            else { HomeView() }
        }
            .onOpenURL { app.openURL($0) }
            .alert("Import this file?", isPresented: Binding(get: { app.fileToConfirm != nil }, set: { if !$0 { app.fileToConfirm = nil } })) {
                Button("Import") { app.confirmOpenedFile() }
                Button("Cancel", role: .cancel) { app.fileToConfirm = nil }
            } message: {
                Text("“\(app.fileToConfirm?.lastPathComponent ?? "")” was opened with \(app.store.settings.name). Importing it replaces what \(app.store.settings.name) has read about your day until the next sync with Chronicles. Import it only if it is a Chronicles export you made.")
            }
            .onChange(of: phase) { _, p in
                // The lock timer first, before anything is drawn: a Smith that sat too long
                // comes back locked, never showing the day for a moment
                if p != .inactive { app.chronicles.checkAutoLock() }
                if p == .active { Task { await app.becameActive() } }
            }
            #if os(iOS)
            // The app switcher keeps a picture of the screen: not of the day, the chat or a letter
            .overlay { if phase != .active { Theme.ink.ignoresSafeArea() } }
            #endif
            .onChange(of: app.chronicles.state) { _, _ in
                app.brain.refreshHeadline()
                #if os(macOS)
                // The day's greeting waited for this if Smith was locked when the Mac woke
                if app.chronicles.isUnlocked { WakeWatcher.shared.smithUnlocked() }
                #endif
                app.syncReminderNotifications()
                Task { await app.safety.refresh() }
            }
            .onChange(of: app.chronicles.lastSync) { _, _ in
                app.brain.refreshHeadline()
                app.syncDoseNotifications()
            }
            .task { await app.becameActive() }
            .onReceive(NotificationCenter.default.publisher(for: .smithTalk)) { _ in app.listenOnce() }
            .preferredColorScheme(.dark)
    }
}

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
            .frame(width: 420, height: 640)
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

extension AppModel {
    /// Wake word with the request in the same breath: "Hey Smith, what's on today?"
    func typedSpoken(_ text: String) {
        guard chronicles.isUnlocked else { return }
        showChat = true
        Task {
            await brain.send(text, spoken: true)
            listenForReplyIfHandsFree()
        }
    }
}

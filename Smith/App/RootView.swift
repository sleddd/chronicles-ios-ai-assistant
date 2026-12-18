import SwiftUI
import SmithCore

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if app.chronicles.isLocked { LockView() }
            else if app.safety.isChecking { CheckingView() }
            else if app.safety.needsConsent { ConsentView() }
            else { AppShell() }
        }
            .onOpenURL { openedURL in app.openURL(openedURL) }
            // The accent chosen in Chronicles, everywhere Smith's accent shows (kept from the last
            // read, so it shows from the start, even while locked)
            .onChange(of: app.store.settings.chroniclesAccent, initial: true) { _, accent in AccentPalette.shared.saved = accent }
            .alert("Import this file?", isPresented: Binding(get: { app.fileToConfirm != nil }, set: { isPresented in if !isPresented { app.fileToConfirm = nil } })) {
                Button("Import") { app.confirmOpenedFile() }
                Button("Cancel", role: .cancel) { app.fileToConfirm = nil }
            } message: {
                Text("“\(app.fileToConfirm?.lastPathComponent ?? "")” was opened with \(app.store.settings.name). Importing it replaces what \(app.store.settings.name) has read about your day until the next sync with Chronicles. Import it only if it is a Chronicles export you made.")
            }
            .onChange(of: phase) { _, newPhase in
                // The lock timer first, before anything is drawn: a Smith that sat too long
                // comes back locked, never showing the day for a moment
                if newPhase != .inactive { app.chronicles.checkAutoLock() }
                if newPhase == .active { Task { await app.becameActive() } }
            }
            #if os(iOS)
            // The app switcher keeps a picture of the screen: not of the day, the chat or a letter
            .overlay { if phase != .active { Theme.ink.ignoresSafeArea() } }
            #endif
            .onChange(of: app.chronicles.state) { _, _ in
                // Locked: every placeholder is forgotten with the rest of what Smith held
                if !app.chronicles.isUnlocked { PrivacyShield.shared.forget() } else { app.updatePrivacyShield() }
                app.brain.refreshHeadline()
                #if os(macOS)
                // The day's greeting waited for this if Smith was locked when the Mac woke
                if app.chronicles.isUnlocked { WakeWatcher.shared.smithUnlocked() }
                #endif
                app.syncReminderNotifications()
                Task { await app.safety.refresh() }
                Task { await app.syncAppleHealth() }
            }
            .onChange(of: app.chronicles.lastSync, initial: true) { _, _ in
                app.updatePrivacyShield()
                app.brain.refreshHeadline()
                app.syncDoseNotifications()
            }
            .task { await app.becameActive() }
            .preferredColorScheme(.dark)
    }
}

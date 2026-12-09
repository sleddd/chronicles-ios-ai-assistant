import SwiftUI
import SmithCore

/// Settings: one card after another. The larger cards are in files of their own
/// (SettingsAICard, SettingsSmithCard, SettingsWeatherCard, SettingsElevenLabsCard,
/// SettingsChroniclesCards, SettingsLettersCard); the short ones are here.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var confirmErase = false
    @State private var confirmChroniclesReset = false

    var body: some View {
        let store = app.store
        let name = store.settings.name
        GlassSheet(title: "Settings") {
            Group {
                SettingsAICard()
                SettingsSmithCard()
                SettingsWeatherCard()
                SettingsElevenLabsCard()
                SettingsChroniclesCards()
            }
            Group {
                memory
                updates
                SettingsLettersCard()
                SettingsDevicesCard()
                heySmith
                #if os(macOS)
                macSection
                #endif
            }
            GlassCard(title: "Erase") {
                Button("Remove Chronicles data from this device") { confirmChroniclesReset = true }
                    .buttonStyle(.tap).foregroundStyle(Theme.rose)
                Caption("Signs out and deletes the Chronicles data \(name) keeps here. What \(name) knows about you, conversation summaries and letters stay.", size: 10, color: Theme.faint)
                Button("Erase everything \(name) stores on this device") { confirmErase = true }.buttonStyle(.tap).foregroundStyle(Theme.rose)
                    .padding(.top, 6)
            }
        }
        .removeChroniclesAlert(isPresented: $confirmChroniclesReset)
        .alert("Erase everything?", isPresented: $confirmErase) {
            Button("Erase", role: .destructive) {
                // Signed out first, so nothing is synced back onto the device just erased
                app.chronicles.disconnect()
                app.startOver()
                store.eraseAll()
                app.brain.refreshHeadline()
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Deletes \(name)'s data on this device: Chronicles data, journal summaries, what \(name) knows about you, conversation summaries, letters and settings.") }
    }

    @ViewBuilder private var memory: some View {
        let store = app.store
        let s = store.settings
        GlassCard(title: "Memory and concerns") {
            Toggle("Memory", isOn: store.setting(\.memoryEnabled))
            Button("See what \(s.name) remembers") { app.page = .me }
                .buttonStyle(.tap).foregroundStyle(Theme.violet).font(Theme.rounded(13, .medium))
            Text("\(s.name) may mention a concern at most once a week:").font(Theme.rounded(13)).foregroundStyle(Theme.dim)
            ForEach(Concern.Area.allCases, id: \.self) { area in
                Toggle(area.label, isOn: Binding(get: { !s.concerns.disabledAreas.contains(area) },
                    set: { on in store.updateSettings { if on { $0.concerns.disabledAreas.remove(area) } else { $0.concerns.disabledAreas.insert(area) } } }))
            }
            Caption("Safety warnings can't be turned off.", size: 10, color: Theme.faint)
        }
    }

    @ViewBuilder private var updates: some View {
        let store = app.store
        GlassCard(title: "Updates") {
            Picker("Tell me when data is behind", selection: store.setting(\.freshness.threshold)) {
                ForEach(Freshness.Threshold.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle("Export reminders", isOn: store.setting(\.freshness.exportReminders))
            Toggle("Sync reminders", isOn: store.setting(\.freshness.syncReminders))
            Toggle("iPad install reminders", isOn: store.setting(\.freshness.installReminders))
            if let exp = InstallInfo.expiration { Caption("This install expires \(exp.formatted(date: .abbreviated, time: .shortened))", size: 10, color: Theme.faint) }
        }
    }

    @ViewBuilder private var heySmith: some View {
        let name = CompanionName.resolved(app.store.settings.name)
        GlassCard(title: "\"Hey \(name)\"") {
            Text("Use Vocal Shortcuts so \"Hey \(name)\" works even when \(name) is closed:").font(Theme.rounded(13))
            Text("1. Open Accessibility → Vocal Shortcuts.\n2. Add Action → choose the shortcut \"Talk to Smith\".\n3. Type \"Hey \(name)\" and say it three times.")
                .font(Theme.rounded(13)).foregroundStyle(Theme.dim)
            Button("Open Accessibility settings") { openVocalShortcuts() }.buttonStyle(.tap).foregroundStyle(Theme.violet)
            Caption("\(name) then listens, and after each reply listens again, so you can simply answer. Silence or \"that's all\" ends it.", size: 10, color: Theme.faint)
            Caption("You can also say \"Hey Siri, ask Smith …\" in one go (Siri knows the app as Smith).", size: 10, color: Theme.faint)
        }
    }

    #if os(macOS)
    @ViewBuilder private var macSection: some View {
        GlassCard(title: "Mac") {
            Toggle("Start at login", isOn: Binding(get: { LoginItem.isEnabled }, set: { LoginItem.set($0) }))
            Toggle("Greet me on the first wake of the day", isOn: app.store.setting(\.greetOnWake))
            Toggle("Listen for \"\(WakeWordListener.phrase)\" while in the menu bar", isOn: Binding(get: { app.store.settings.macWakeWord }, set: { on in
                app.store.updateLocalSettings { $0.macWakeWord = on }
                if on { WakeWordListener.shared.start() } else { WakeWordListener.shared.stop() }
            }))
            // What the microphone does while this is on: plain to read
            Caption("Listening happens on this Mac; nothing is sent until you say \"\(WakeWordListener.phrase)\" (\"Hey Smith\" works too). The microphone light stays on while it's enabled.", size: 10, color: Theme.dim)
            Caption("Shortcut: ⌥Space opens Smith from anywhere.", size: 10, color: Theme.faint)
        }
    }
    #endif

    private func openVocalShortcuts() {
        #if os(macOS)
        if let u = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension") { NSWorkspace.shared.open(u) }
        #else
        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
        #endif
    }
}

import SwiftUI
import SmithCore

/// Settings: one card after another. The larger cards are in files of their own
/// (SettingsAICard, SettingsSmithCard, SettingsWeatherCard, SettingsElevenLabsCard,
/// SettingsChroniclesCards, SettingsLettersCard); the short ones are here.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var confirmErase = false
    #if os(macOS)
    /// Why turning start-at-login on or off didn't take, as the system said.
    @State private var loginItemProblem: String? = LoginItem.problem
    #endif
    @State private var confirmChroniclesReset = false

    var body: some View {
        let store = app.store
        let name = store.settings.name
        GlassSheet(title: "Settings") {
            Group {
                SettingsAICard()
                SettingsSmithCard()
                SettingsWeatherCard()
                SettingsSpeechCard()
                SettingsElevenLabsCard()
                SettingsChroniclesCards()
            }
            Group {
                memory
                updates
                SettingsLettersCard()
                SettingsDevicesCard()
                #if os(macOS)
                heySmith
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
            Button("Erase", role: .destructive) { app.eraseEverything() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Deletes \(name)'s data on this device: Chronicles data, journal summaries, what \(name) knows about you, conversation summaries, letters and settings.") }
    }

    @ViewBuilder private var memory: some View {
        let store = app.store
        let settings = store.settings
        GlassCard(title: "Memory and concerns") {
            Toggle("Memory", isOn: store.setting(\.memoryEnabled))
            Toggle("Reference saved memories", isOn: store.setting(\.referenceSavedMemories))
            Toggle("Reference chat history", isOn: store.setting(\.referenceChatHistory))
            Toggle("Reference Chronicles entries", isOn: store.setting(\.referenceChroniclesEntries))
            Toggle("Save chats to Chronicles when they close", isOn: store.setting(\.saveChatsToChronicles))
            Button(app.brain.dreaming ? "Dreaming…" : "Dream now") { Task { await app.brain.dream(asked: true) } }
                .buttonStyle(.tap).foregroundStyle(Theme.planAccent).font(Theme.rounded(13, .medium)).disabled(app.brain.dreaming)
            Button("See what \(settings.name) remembers") { app.navigate(to: .aboutMe) }
                .buttonStyle(.tap).foregroundStyle(Theme.planAccent).font(Theme.rounded(13, .medium))
            Text("\(settings.name) may mention a concern at most once a week:").font(Theme.rounded(13)).foregroundStyle(Theme.dim)
            ForEach(Concern.Area.allCases, id: \.self) { area in
                Toggle(area.label, isOn: Binding(get: { !settings.concerns.disabledAreas.contains(area) },
                    set: { isOn in store.updateSettings { storedSettings in if isOn { storedSettings.concerns.disabledAreas.remove(area) } else { storedSettings.concerns.disabledAreas.insert(area) } } }))
            }
            Caption("Safety warnings can't be turned off.", size: 10, color: Theme.faint)
        }
    }

    @ViewBuilder private var updates: some View {
        let store = app.store
        GlassCard(title: "Updates") {
            SettingRow("Tell me when data is behind") { Picker("Tell me when data is behind", selection: store.setting(\.freshness.threshold)) {
                ForEach(Freshness.Threshold.allCases, id: \.self) { Text($0.label).tag($0) }
            }.labelsHidden() }
            Toggle("Export reminders", isOn: store.setting(\.freshness.exportReminders))
            Toggle("Sync reminders", isOn: store.setting(\.freshness.syncReminders))
            Toggle("iPad install reminders", isOn: store.setting(\.freshness.installReminders))
            if let expiration = InstallInfo.expiration { Caption("This install expires \(expiration.formatted(date: .abbreviated, time: .shortened))", size: 10, color: Theme.faint) }
        }
    }

    #if os(macOS)
    @ViewBuilder private var heySmith: some View {
        let name = CompanionName.resolved(app.store.settings.name)
        GlassCard(title: "\"Hey \(name)\"") {
            Text("Use Vocal Shortcuts so \"Hey \(name)\" works even when \(name) is closed:").font(Theme.rounded(13))
            Text("1. Open Accessibility → Vocal Shortcuts.\n2. Add Action → choose the shortcut \"Talk to Smith\".\n3. Type \"Hey \(name)\" and say it three times.")
                .font(Theme.rounded(13)).foregroundStyle(Theme.dim)
            Button("Open Accessibility settings") { openVocalShortcuts() }.buttonStyle(.tap).foregroundStyle(Theme.planAccent)
            Caption("\(name) then listens, and after each reply listens again, so you can simply answer. Silence or \"that's all\" ends it.", size: 10, color: Theme.faint)
            Caption("You can also say \"Hey Siri, ask Smith …\" in one go (Siri knows the app as Smith).", size: 10, color: Theme.faint)
        }
    }

    @ViewBuilder private var macSection: some View {
        GlassCard(title: "Mac") {
            Toggle("Show Smith in the menu bar", isOn: Binding(get: { app.store.settings.showMenuBarIcon }, set: { shown in app.store.updateLocalSettings { $0.showMenuBarIcon = shown } }))
            Toggle("Start at login", isOn: Binding(get: { LoginItem.isEnabled }, set: { startAtLogin in loginItemProblem = LoginItem.set(startAtLogin) }))
            if let loginItemProblem { Caption(loginItemProblem, size: 10, color: Theme.dim) }
            Toggle("Greet me on the first wake of the day", isOn: app.store.setting(\.greetOnWake))
            Toggle("Listen for \"\(WakeWordListener.phrase)\" in the background", isOn: Binding(get: { app.store.settings.macWakeWord }, set: { isOn in
                app.store.updateLocalSettings { $0.macWakeWord = isOn }
                if isOn { WakeWordListener.shared.start() } else { WakeWordListener.shared.stop() }
            }))
            // What the microphone does while this is on: plain to read
            Caption("Listening happens on this Mac; nothing is sent until you say \"\(WakeWordListener.phrase)\" (\"Hey Smith\" works too). The microphone light stays on while it's enabled.", size: 10, color: Theme.dim)
            Caption(HotKey.shared.problem ?? "Shortcut: ⌥Space opens Smith from anywhere.", size: 10, color: HotKey.shared.problem == nil ? Theme.faint : Theme.dim)
        }
    }
    #endif

    private func openVocalShortcuts() {
        #if os(macOS)
        if let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension") { NSWorkspace.shared.open(settingsURL) }
        #else
        if let settingsURL = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(settingsURL) }
        #endif
    }
}

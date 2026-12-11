import SwiftUI
import SmithCore

/// Settings → Smith: the name, the voice and how replies are spoken; and the words never used.
struct SettingsSmithCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let store = app.store
        let settings = store.settings
        GlassCard(title: "Smith") {
            // The name first: it is who the companion is, whichever persona is chosen
            // The label, with its field directly under it
            VStack(alignment: .leading, spacing: 8) {
                Text("Name")
                // Saved when they finish typing, not for each letter
                CommitField(value: settings.name, prompt: CompanionName.fallback) { newName in store.updateSettings { $0.name = newName } }
                    .textFieldStyle(.plain).accessibilityLabel("Name")
                    .fieldBox().frame(maxWidth: 360)
            }
            Caption("What your companion is called: how it thinks of itself, and how you can address it.", size: 10, color: Theme.faint)
            SettingRow("Expression style") { Picker("Expression style", selection: Binding(get: { settings.selectedPersona }, set: { persona in
                guard persona != settings.selectedPersona else { return }
                store.updateSettings { $0.selectedPersona = persona }
            })) {
                ForEach(CompanionPersona.allCases, id: \.self) { persona in
                    Text(persona.label).tag(persona)
                }
            }.labelsHidden() }
            Caption("Your selection applies on the next turn of this conversation.", size: 10, color: Theme.faint)
            PersonaCardView(persona: settings.selectedPersona)
                .id(settings.selectedPersona)
            VoicePicker(title: "Voice", selection: Binding(get: { settings.smithVoiceID }, set: { voiceID in store.updateLocalSettings { $0.smithVoiceID = voiceID }; app.applyVoiceSettings() }),
                        sample: "Good morning. Here's what's on today.")
            VStack(alignment: .leading, spacing: 12) {
                Text("Speaking speed")
                CommitSlider(value: Double(settings.speechRate)) { speed in
                    store.updateLocalSettings { $0.speechRate = Float(speed) }; app.applyVoiceSettings()
                }
                .accessibilityLabel("Speaking speed")
            }
            SettingRow("When I pause, wait") { Picker("When I pause, wait", selection: Binding(get: { VoiceIO.pause(settings.sendAfterPause) }, set: { pause in store.updateSettings { $0.sendAfterPause = pause }; app.applyVoiceSettings() })) {
                Text("1.5 seconds").tag(1.5); Text("2 seconds").tag(2.0); Text("3 seconds").tag(3.0); Text("4 seconds").tag(4.0)
            }.labelsHidden() }
            #if os(iOS)
            Toggle("Talk through my headphones' microphone", isOn: Binding(get: { settings.useHeadsetMicrophone }, set: { useHeadset in store.updateLocalSettings { $0.useHeadsetMicrophone = useHeadset }; app.applyVoiceSettings() }))
            Caption("Off: the iPad's own microphone listens, and headphones keep their better sound while \(settings.name) speaks.", size: 10, color: Theme.faint)
            #endif
            Toggle("Mute \(settings.name) (text only)", isOn: Binding(get: { settings.muted }, set: { app.setMuted($0) }))
            Toggle("Speak replies to typed messages", isOn: store.setting(\.speakTypedReplies))
            Toggle("Mention a goal in the morning briefing", isOn: store.setting(\.goalMentionInBriefing))
            Toggle("Temperatures in °F", isOn: Binding(get: { settings.fahrenheit }, set: { inFahrenheit in store.updateSettings { $0.fahrenheit = inFahrenheit }; app.applyVoiceSettings() }))
            Caption("Voices: download Enhanced or Premium voices in System Settings → Accessibility → Spoken Content.", size: 10, color: Theme.faint)
            PromptViewer(title: "See the full chat prompt") { app.brain.chatSystemText() }
                .id(settings.selectedPersona)
        }

        GlassCard(title: "Words \(settings.name) never uses") {
            Text("Add any word or phrase you never want to hear from \(settings.name), in chat or in letters. It's added to the built-in list (things like \"I'm proud of you\" and \"haha\").")
                .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            WordList(words: settings.customBannedPhrases, prompt: "Add a word or phrase",
                     add: { phrase in store.updateSettings { $0.customBannedPhrases.append(phrase) } },
                     remove: { phrase in store.updateSettings { storedSettings in storedSettings.customBannedPhrases.removeAll { $0 == phrase } } })
        }
    }
}

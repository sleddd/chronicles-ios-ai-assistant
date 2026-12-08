import SwiftUI
import AVFoundation
import SmithCore

/// Settings → Smith: the name, the voice and how replies are spoken; and the words never used.
struct SettingsSmithCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let store = app.store
        let s = store.settings
        GlassCard(title: "Smith") {
            Picker("Persona", selection: Binding(get: { s.selectedPersona }, set: { persona in
                guard persona != s.selectedPersona else { return }
                store.updateSettings { $0.selectedPersona = persona }
            })) {
                ForEach(CompanionPersona.allCases, id: \.self) { persona in
                    Text(persona.label).tag(persona)
                }
            }
            Caption(s.selectedPersona.summary, size: 10, color: Theme.dim)
            Caption("Expression changes on the next turn. Your conversation and memory continue.", size: 10, color: Theme.faint)
            PersonaCardView(persona: s.selectedPersona)
                .id(s.selectedPersona)
            // The label, with its field directly under it
            VStack(alignment: .leading, spacing: 8) {
                Text("Name")
                // Saved when they finish typing, not for each letter
                CommitField(value: s.name, prompt: "Smith") { v in store.updateSettings { $0.name = v } }
                    .textFieldStyle(.plain).accessibilityLabel("Name")
                    .fieldBox().frame(maxWidth: 360)
            }
            Caption("What your companion is called: how it thinks of itself, and how you can address it.", size: 10, color: Theme.faint)
            if let guidance = s.selectedPersona.voiceGuidance {
                Caption(guidance, size: 10, color: Theme.dim)
            }
            VoicePicker(title: "Voice", selection: Binding(get: { s.smithVoiceID }, set: { v in store.updateLocalSettings { $0.smithVoiceID = v }; app.applyVoiceSettings() }),
                        sample: "Good morning. Here's what's on today.")
            HStack {
                Text("Speaking speed")
                CommitSlider(value: Double(s.speechRate)) { v in
                    store.updateLocalSettings { $0.speechRate = Float(v) }; app.applyVoiceSettings()
                }
                .accessibilityLabel("Speaking speed")
            }
            Picker("When I pause, wait", selection: Binding(get: { VoiceIO.pause(s.sendAfterPause) }, set: { v in store.updateSettings { $0.sendAfterPause = v }; app.applyVoiceSettings() })) {
                Text("1.5 seconds").tag(1.5); Text("2 seconds").tag(2.0); Text("3 seconds").tag(3.0); Text("4 seconds").tag(4.0)
            }
            Toggle("Mute \(s.name) (text only)", isOn: Binding(get: { s.muted }, set: { app.setMuted($0) }))
            Toggle("Speak replies to typed messages", isOn: store.setting(\.speakTypedReplies))
            Toggle("Mention a goal in the morning briefing", isOn: store.setting(\.goalMentionInBriefing))
            Toggle("Temperatures in °F", isOn: Binding(get: { s.fahrenheit }, set: { v in store.updateSettings { $0.fahrenheit = v }; app.applyVoiceSettings() }))
            Caption("Voices: download Enhanced or Premium voices in System Settings → Accessibility → Spoken Content.", size: 10, color: Theme.faint)
            PromptViewer(title: "See the full chat prompt") { app.brain.chatSystemText() }
        }

        GlassCard(title: "Words \(s.name) never uses") {
            Text("Add any word or phrase you never want to hear from \(s.name), in chat or in letters. It's added to the built-in list (things like \"I'm proud of you\" and \"haha\").")
                .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            WordList(words: s.customBannedPhrases, prompt: "Add a word or phrase",
                     add: { phrase in store.updateSettings { $0.customBannedPhrases.append(phrase) } },
                     remove: { phrase in store.updateSettings { $0.customBannedPhrases.removeAll { $0 == phrase } } })
        }
    }
}

/// One of the device's own voices, with a button to hear it.
struct VoicePicker: View {
    @Environment(AppModel.self) private var app
    let title: String
    let selection: Binding<String?>
    let sample: String

    var body: some View {
        HStack {
            Picker(title, selection: selection) {
                Text("Best available").tag(String?.none)
                ForEach(VoiceIO.choosableVoices, id: \.identifier) { v in Text(v.name.contains("(") ? v.name : "\(v.name) (\(v.quality.label))").tag(Optional(v.identifier)) }
            }
            Button { app.voice.preview(.apple(selection.wrappedValue), text: sample) } label: { Image(systemName: "play.circle") }
                .buttonStyle(.tap).help("Hear this voice").accessibilityLabel("Hear this voice")
        }
    }
}

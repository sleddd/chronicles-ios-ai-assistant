import SwiftUI
import SmithCore

/// Settings → Voice: everything about sound. The computer voice and how fast it speaks, how long a
/// pause sends what they said, the headphones' microphone, mute, and speaking replies to typing.
struct SettingsSpeechCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let store = app.store
        let settings = store.settings
        GlassCard(title: "Speech") {
            VoicePicker(title: "Computer voice", selection: Binding(get: { settings.smithVoiceID }, set: { voiceID in store.updateLocalSettings { $0.smithVoiceID = voiceID }; app.applyVoiceSettings() }),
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
            Caption("Voices: download Enhanced or Premium voices in System Settings → Accessibility → Spoken Content.", size: 10, color: Theme.faint)
        }
    }
}

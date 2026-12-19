import SwiftUI
import SmithCore

/// Settings → ElevenLabs voices: the key, and a voice each for Smith and for letters.
struct SettingsElevenLabsCard: View {
    @Environment(AppModel.self) private var app
    @State private var elevenKey = ""
    @State private var elevenVoices: [ElevenLabs.Voice] = []
    @State private var elevenError: String?
    @State private var elevenLoading = false
    @State private var hasElevenKey = false
    @State private var elevenStatus: String?

    /// The voices as last loaded, kept while Smith runs: opening Settings again shows them
    /// without asking ElevenLabs each time.
    private static var loadedVoices: [ElevenLabs.Voice] = []

    var body: some View {
        let store = app.store
        let settings = store.settings
        GlassCard(title: "ElevenLabs voices") {
            Toggle("Use ElevenLabs voices", isOn: Binding(get: { settings.useElevenLabs }, set: { isOn in
                store.updateSettings { $0.useElevenLabs = isOn }; app.applyVoiceSettings()
                if isOn && elevenVoices.isEmpty { loadElevenVoices() }
            }))
            HStack {
                SecureField("", text: $elevenKey, prompt: Text(hasElevenKey ? "Key saved ✓ — paste a new one to replace it" : "ElevenLabs API key").foregroundStyle(Theme.faint))
                    .textFieldStyle(.plain)
                    .onSubmit(saveElevenKey).accessibilityLabel("ElevenLabs API key").fieldBox()
                Button("Save", action: saveElevenKey).buttonStyle(.tap).foregroundStyle(Theme.planAccent)
                    .disabled(elevenKey.trimmingCharacters(in: .whitespaces).isEmpty)
                if hasElevenKey {
                    Button("Remove") {
                        ElevenLabs.apiKey = nil; hasElevenKey = false; elevenVoices = []; Self.loadedVoices = []; elevenStatus = "Key removed."
                        store.updateSettings { $0.useElevenLabs = false }; app.applyVoiceSettings()
                    }.buttonStyle(.tap).foregroundStyle(Theme.dim)
                }
            }
            if elevenLoading {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Checking your key and loading your voices…").font(Theme.rounded(12)) }
            } else if let status = elevenStatus {
                Text(status).font(Theme.rounded(12)).foregroundStyle(Theme.teal)
            }
            if hasElevenKey && !elevenVoices.isEmpty {
                elevenPicker("\(settings.name)’s voice", selection: Binding(get: { settings.elevenSmithVoice }, set: { smithVoiceID in
                    store.updateSettings { $0.elevenSmithVoice = smithVoiceID }; app.applyVoiceSettings() }),
                    sample: "Good morning. Here’s what’s on today.", model: settings.elevenModel)
                elevenPicker("Letters voice", selection: Binding(get: { settings.elevenHenryVoice }, set: { henryVoiceID in
                    store.updateSettings { $0.elevenHenryVoice = henryVoiceID }; app.applyVoiceSettings() }),
                    sample: "I’ve been thinking about you all day.", model: .v4)
                SettingRow("Model") { Picker("Model", selection: Binding(get: { settings.elevenModel }, set: { model in store.updateSettings { $0.elevenModel = model }; app.applyVoiceSettings() })) {
                    ForEach(ElevenLabs.Model.allCases, id: \.self) { Text($0.label).tag($0) }
                }.labelsHidden() }
                SettingRow("Expression") { Picker("Expression", selection: Binding(get: { settings.elevenExpression }, set: { expression in store.updateSettings { $0.elevenExpression = expression }; app.applyVoiceSettings() })) {
                    ForEach(ElevenLabs.Expression.allCases, id: \.self) { Text($0.label).tag($0) }
                }.labelsHidden() }
                Caption("Only Eleven v4 and v4 Turbo perform \(settings.name)'s emotes out loud (*laughs*, *sighs*, *warmly*). Flash, Multilingual and the Apple voice say the words without them. Expressive gives the voice the most room; Steady keeps it even and can flatten them.", size: 10, color: Theme.faint)
                if !settings.elevenModel.performsEmotes {
                    Caption("With \(settings.elevenModel.label.components(separatedBy: " (").first ?? "this model"), \(settings.name)'s laughs and tones aren't heard. Choose Eleven v4 or v4 Turbo to hear them.", size: 10, color: Theme.rose)
                }
            } else if hasElevenKey && !elevenLoading {
                Button("Load my voices") { loadElevenVoices() }.buttonStyle(.tap).foregroundStyle(Theme.planAccent)
            }
            if let shownError = elevenError ?? app.voice.lastVoiceError { Text(shownError).font(Theme.rounded(12)).foregroundStyle(Theme.rose) }
            // What leaves the device, and to whom: plain to read
            Caption("What \(settings.name) says aloud (and a letter when you press Hear it) is sent to ElevenLabs to become speech. If it can’t be reached, the Apple voice speaks instead. The key is \(Keychain.storageDescription.lowercased()).", size: 10, color: Theme.dim)
        }
        .onAppear {
            hasElevenKey = ElevenLabs.apiKey != nil
            elevenVoices = Self.loadedVoices
            // Asked for once: after that the list above is shown (Load my voices asks again)
            if hasElevenKey && elevenVoices.isEmpty { loadElevenVoices() }
        }
    }

    private func elevenPicker(_ title: String, selection: Binding<String?>, sample: String, model: ElevenLabs.Model) -> some View {
        SettingRow(title) {
            HStack(spacing: 12) {
                Picker(title, selection: selection) {
                    Text("Apple voice").tag(String?.none)
                    ForEach(elevenVoices) { voice in Text(voice.detail.isEmpty ? voice.name : "\(voice.name) · \(voice.detail)").tag(Optional(voice.id)) }
                }
                .labelsHidden()
                Button {
                    if let voiceID = selection.wrappedValue { app.voice.preview(.eleven(voice: voiceID, model: model), text: sample) }
                } label: {
                    Image(systemName: "play.circle").font(.system(size: 20, weight: .light)).foregroundStyle(Theme.planAccent)
                }
                .buttonStyle(.tap).disabled(selection.wrappedValue == nil)
                .help("Hear this voice").accessibilityLabel("Hear this voice")
            }
        }
    }

    private func saveElevenKey() {
        let key = elevenKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        ElevenLabs.apiKey = key
        elevenKey = ""
        hasElevenKey = ElevenLabs.apiKey != nil
        guard hasElevenKey else { elevenError = "That key couldn’t be saved on this device."; return }
        loadElevenVoices(announce: true)
    }

    /// Checks the key by loading the voices. After a new key: switch ElevenLabs on,
    /// give Smith and the letters a voice if they have none, and say hello in Smith's new voice.
    private func loadElevenVoices(announce: Bool = false) {
        // One at a time: a second tap while the list is on its way does nothing
        guard !elevenLoading, let key = ElevenLabs.apiKey else { return }
        elevenLoading = true; elevenError = nil; elevenStatus = nil
        Task {
            defer { elevenLoading = false }
            do {
                let voices = try await ElevenLabs.voices(key: key)
                elevenVoices = voices
                Self.loadedVoices = voices
                if announce, let first = voices.first {
                    let store = app.store
                    store.updateSettings { settings in
                        settings.useElevenLabs = true
                        if settings.elevenSmithVoice == nil || !voices.contains(where: { $0.id == settings.elevenSmithVoice }) { settings.elevenSmithVoice = first.id }
                        if settings.elevenHenryVoice == nil || !voices.contains(where: { $0.id == settings.elevenHenryVoice }) {
                            settings.elevenHenryVoice = (voices.dropFirst().first ?? first).id
                        }
                    }
                    app.applyVoiceSettings()
                    let name = voices.first { $0.id == store.settings.elevenSmithVoice }?.name ?? first.name
                    elevenStatus = "Key saved. \(voices.count) voices loaded — \(store.settings.name) now speaks as \(name). Pick another below."
                    app.voice.preview(app.smithSpeaker, text: "Hello. This is my new voice. Pick another in Settings if you’d like.")
                } else {
                    elevenStatus = "\(voices.count) voices loaded."
                }
            } catch {
                elevenError = error.localizedDescription
            }
        }
    }
}

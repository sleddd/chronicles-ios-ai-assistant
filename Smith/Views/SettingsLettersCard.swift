import SwiftUI
import SmithCore

/// Settings → Letters: who signs them, how they sound, sample letters and the letter rules.
struct SettingsLettersCard: View {
    @Environment(AppModel.self) private var app
    @State private var newSample = ""
    /// Every sample goes along with each letter request, so there is room for a few, not many.
    static let maxSamples = 8
    static let maxSampleLength = 6000

    var body: some View {
        let store = app.store
        let h = store.settings.henry
        let name = store.settings.name
        SectionLabel("Letters")
        GlassCard {
            Text("Signed by").font(Theme.rounded(13, .medium))
            // Both saved when they finish typing, not for each letter
            CommitField(value: h.name, prompt: name) { v in store.updateSettings { $0.henry.name = v } }
                .textFieldStyle(.plain).accessibilityLabel("Signed by")
                .padding(8).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            Text("Leave blank to have \(name) write them, or give any name you like.").font(Theme.rounded(11)).foregroundStyle(Theme.dim)
            Text("Who they are").font(Theme.rounded(13, .medium))
            CommitField(value: h.description, prompt: "Their voice, how they speak to you, your history together, pet names, what they admire in you, what they'd never say…",
                        axis: .vertical) { v in store.updateSettings { $0.henry.description = v } }
                .textFieldStyle(.plain).lineLimit(3...12).accessibilityLabel("Who they are")
                .padding(8).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Text("Playful").font(Theme.rounded(12))
                CommitSlider(value: h.romance) { v in store.updateSettings { $0.henry.romance = v } }.accessibilityLabel("Playful to romantic")
                Text("Romantic").font(Theme.rounded(12))
            }
            HStack {
                Text("Plain").font(Theme.rounded(12))
                CommitSlider(value: h.poetry) { v in store.updateSettings { $0.henry.poetry = v } }.accessibilityLabel("Plain to poetic")
                Text("Poetic").font(Theme.rounded(12))
            }
            Picker("Length", selection: store.setting(\.henry.length)) {
                Text("A note").tag(HenryPersona.Length.note); Text("A letter").tag(HenryPersona.Length.letter); Text("A long letter").tag(HenryPersona.Length.longLetter)
            }.pickerStyle(.segmented)
            Text("Sample letters").font(Theme.rounded(13, .medium))
            ForEach(Array(h.samples.enumerated()), id: \.offset) { i, sample in
                HStack(alignment: .top) {
                    Text(sample).font(Theme.serif(12)).lineLimit(3)
                    Spacer()
                    // Only if this sample is still the one at this place in the list
                    Button { store.updateSettings { s in if s.henry.samples.indices.contains(i), s.henry.samples[i] == sample { s.henry.samples.remove(at: i) } } } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.plain).help("Remove this sample").accessibilityLabel("Remove sample \(i + 1)")
                }
            }
            if h.samples.count < Self.maxSamples {
                HStack {
                    TextField("", text: $newSample, prompt: Text("Paste a sample letter").foregroundStyle(Theme.faint), axis: .vertical).textFieldStyle(.plain)
                        .lineLimit(1...8).accessibilityLabel("Sample letter")
                    Button("Add", action: addSample).buttonStyle(.plain).foregroundStyle(Theme.violet)
                        .disabled(newSample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } else {
                Caps("That's as many samples as a letter request can carry. Remove one to add another.", size: 10, color: Theme.faint)
            }
            Text("Letter rules").font(Theme.rounded(13, .medium))
            LetterRulesEditor()
            Toggle("Draw on my day (goals and the general journal summary only)", isOn: store.setting(\.henry.drawOnMyDay))
            Toggle(h.name.isEmpty ? "Use what \(name) knows about me" : "Let \(store.settings.letterName) use what \(name) knows about me",
                   isOn: Binding(get: { store.aboutYou.shareWithHenry }, set: { store.aboutYou.shareWithHenry = $0 }))
            VoicePicker(title: "Letters voice", selection: Binding(get: { store.settings.henryVoiceID }, set: { v in store.updateLocalSettings { $0.henryVoiceID = v } }),
                        sample: "I've been thinking about you all day.")
            PromptViewer(title: "See the full letter prompt") { HenryWriter.requestText(store: store) }
        }
    }

    private func addSample() {
        let sample = String(newSample.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxSampleLength))
        guard !sample.isEmpty else { return }
        app.store.updateSettings { s in if s.henry.samples.count < Self.maxSamples { s.henry.samples.append(sample) } }
        newSample = ""
    }
}

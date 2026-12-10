import SwiftUI
import SmithCore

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
                ForEach(VoiceIO.choosableVoices, id: \.identifier) { voice in Text(voice.name.contains("(") ? voice.name : "\(voice.name) (\(voice.quality.label))").tag(Optional(voice.identifier)) }
            }
            Button { app.voice.preview(.apple(selection.wrappedValue), text: sample) } label: { Image(systemName: "play.circle") }
                .buttonStyle(.tap).help("Hear this voice").accessibilityLabel("Hear this voice")
        }
    }
}

import SwiftUI
import SmithCore

/// "Hear it" that shows when the voice is loading, and becomes Stop while it plays.
struct HearButton: View {
    var busy: Bool
    var loading: Bool
    var compact = false
    let play: () -> Void
    let stop: () -> Void
    var body: some View {
        Button { busy ? stop() : play() } label: {
            if loading {
                HStack(spacing: 6) { ProgressView().controlSize(.small); if !compact { Text("Loading…") } }
            } else if busy {
                if compact { Image(systemName: "stop.circle") } else { Label("Stop", systemImage: "stop.circle") }
            } else {
                if compact { Image(systemName: "speaker.wave.2") } else { Label("Hear it", systemImage: "speaker.wave.2") }
            }
        }
        .buttonStyle(.tap)
        .help(loading ? "Loading the voice…" : busy ? "Stop" : "Hear it")
        .accessibilityLabel(loading ? "Loading the voice" : busy ? "Stop" : "Hear it")
    }
}

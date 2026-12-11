import SwiftUI
import SmithCore

/// Beside the orb: mutes the companion's voice (replies come as text only), or turns it back on.
/// The same setting as Settings → "Mute … (text only)".
struct MuteButton: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let muted = app.store.settings.muted
        let companion = CompanionName.resolved(app.store.settings.name)
        IconButton(systemName: muted ? "speaker.slash" : "speaker.wave.2",
                   label: muted ? "Unmute \(companion)" : "Mute \(companion)",
                   tint: muted ? Theme.faint : Theme.soft) {
            app.setMuted(!muted)
        }
        .help(muted ? "\(companion) is muted: replies are text only" : "Mute \(companion)")
    }
}

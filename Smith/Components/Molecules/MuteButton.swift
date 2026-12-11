import SwiftUI
import SmithCore

/// Beside the orb: mutes the companion's voice (replies come as text only), or turns it back on.
/// The same setting as Settings → "Mute … (text only)".
struct MuteButton: View {
    @Environment(AppModel.self) private var app

    /// Smaller than the other icon buttons, so it sits quietly beside the orb.
    static let symbolSize: CGFloat = 14
    static let tapSize: CGFloat = 32
    /// The gap between the orb and the mute button beside it.
    static let gapFromOrb = Theme.Space.large

    var body: some View {
        let muted = app.store.settings.muted
        let companion = CompanionName.resolved(app.store.settings.name)
        IconButton(systemName: muted ? "speaker.slash" : "speaker.wave.2",
                   label: muted ? "Unmute \(companion)" : "Mute \(companion)",
                   tint: muted ? Theme.faint : Theme.soft, symbolSize: Self.symbolSize, tapSize: Self.tapSize) {
            app.setMuted(!muted)
        }
        .help(muted ? "\(companion) is muted: replies are text only" : "Mute \(companion)")
    }
}

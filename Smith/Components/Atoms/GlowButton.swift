import SwiftUI

/// The main button on the unlock screen: a bright cyan capsule, lighter at the top, with dark
/// words and a soft cyan glow under it. Until it can be used it looks the same, its words
/// clear; only the glow under it is gone.
struct GlowButton: View {
    let title: String
    var isBusy = false
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        // Not disabled (the shared style would fade it): a tap simply does nothing until it can be used
        Button { if isEnabled { action() } } label: {
            HStack(spacing: 10) {
                if isBusy { ProgressView().controlSize(.small).tint(Theme.glowButtonText) }
                Text(verbatim: title).font(Theme.openSans(19, .regular)).foregroundStyle(Theme.glowButtonText)
            }
            .frame(minWidth: 190).frame(height: 54).padding(.horizontal, 12)
            .background(LinearGradient(colors: [Theme.glowCyanLight, Theme.glowCyan], startPoint: .top, endPoint: .bottom), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.25), lineWidth: 1))
            .shadow(color: Theme.glowCyan.opacity(isEnabled ? 0.45 : 0), radius: 18, y: 6)
            .contentShape(Capsule())
        }
        .buttonStyle(.tap)
        .accessibilityHint(isEnabled ? "" : "Fill in the fields first")
    }
}

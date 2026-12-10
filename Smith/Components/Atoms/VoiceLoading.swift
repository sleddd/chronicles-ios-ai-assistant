import SwiftUI
import SmithCore

/// Shown while the voice is being made, so a wait never looks like nothing happened.
struct VoiceLoading: View {
    let name: String
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Getting \(name)’s voice ready…").font(Theme.rounded(13, .medium)).foregroundStyle(Theme.amber)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Theme.amber.opacity(0.12), in: Capsule())
        .transition(.opacity)
    }
}

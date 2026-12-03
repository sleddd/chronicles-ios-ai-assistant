import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SmithCore

/// The buttons under a letter (and under a reply in the chat): hear it, copy it.

/// Copies a letter or a chat bubble; says "Copied" for a moment.
struct CopyButton: View {
    let text: String
    var compact = false
    var what = "Copy the letter"
    @State private var copied = false
    var body: some View {
        Button {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #else
            UIPasteboard.general.string = text
            #endif
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        } label: {
            let icon = copied ? "checkmark" : "doc.on.doc"
            if compact { Image(systemName: icon) } else { Label(copied ? "Copied" : "Copy", systemImage: icon) }
        }
        .buttonStyle(.tap).help(what).accessibilityLabel(copied ? "Copied" : what)
    }
}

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

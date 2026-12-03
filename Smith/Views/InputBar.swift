import SwiftUI
import SmithCore

/// The typing box: a dark pill under the orb, with send, stop, the microphone and the text-only switch.
struct InputBar: View {
    @Environment(AppModel.self) private var app
    @Binding var text: String
    let prompt: String
    var sidePadding: CGFloat = 40
    let onSend: () -> Void
    @FocusState private var typing: Bool
    /// Shift-Return was pressed: the newline it types is meant, not a send.
    @State private var newlineAllowed = false

    var body: some View {
        let listening = app.voice.state == .listening
        HStack(alignment: .bottom, spacing: 10) {
            if listening {
                // What you're saying appears right here as you speak, growing to fit.
                // Click into it to stop the mic and edit what was heard, right away
                heard
                    .contentShape(Rectangle())
                    .onTapGesture {
                        app.releaseMicToBox()
                        Task { @MainActor in typing = true }
                    }
                    .help("Click to stop listening and edit")
            } else {
                TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Theme.faint), axis: .vertical)
                    .textFieldStyle(.plain).font(Theme.rounded(17)).foregroundStyle(Theme.soft)
                    .lineSpacing(4).lineLimit(1...16)
                    .focusEffectDisabled()
                    .focused($typing)
                    .onSubmit(onSend)
                    .accessibilityLabel(prompt)
                    // Return sends; Shift- or Option-Return starts a new line
                    .onKeyPress(.return, phases: .down) { press in
                        if press.modifiers.contains(.shift) || press.modifiers.contains(.option) {
                            newlineAllowed = true
                            return .ignored
                        }
                        onSend()
                        return .handled
                    }
                    #if os(iOS)
                    // The on-screen keyboard's Return arrives as a typed newline: send instead
                    .onChange(of: text) { old, new in
                        if newlineAllowed { newlineAllowed = false; return }
                        guard new.count == old.count + 1, new.filter({ $0 == "\n" }).count > old.filter({ $0 == "\n" }).count else { return }
                        text = old
                        onSend()
                    }
                    #endif
            }
            if !text.isEmpty && !listening {
                Button(action: onSend) { Image(systemName: "arrow.up.circle.fill").font(.system(size: 20)).foregroundStyle(Theme.violet) }
                    .buttonStyle(.plain).help("Send").accessibilityLabel("Send")
            }
            // Thinking: a small spinner, so it's plain something is happening
            if app.brain.isThinking {
                ProgressView().controlSize(.small).transition(.opacity).help("\(app.store.settings.name) is working on it")
            }
            // Stop: listening, speaking or an answer on its way (Esc does the same)
            if app.isBusy {
                Button { app.stopAll() } label: {
                    Image(systemName: "stop.circle.fill").font(.system(size: 19)).foregroundStyle(Theme.rose)
                }
                .buttonStyle(.plain).help("Stop (Esc)").accessibilityLabel("Stop").transition(.opacity)
            }
            // Dictate into the box: what you say lands here to edit or add to before sending
            // (while the orb is listening, this stops and moves your words here instead of sending)
            Button { app.dictateToBox() } label: {
                Image(systemName: listening ? "mic.fill" : "mic").font(.system(size: 17))
                    .foregroundStyle(listening ? Theme.teal : Theme.dim)
            }
            .buttonStyle(.plain).help(listening ? "Stop and edit in the box" : "Dictate into the box")
            .accessibilityLabel(listening ? "Stop and edit in the box" : "Dictate into the box")
            let muted = app.store.settings.muted
            Button { app.setMuted(!muted) } label: {
                Image(systemName: muted ? "speaker.slash" : "speaker.wave.2")
                    .foregroundStyle(muted ? Theme.amber : Theme.dim)
            }
            .buttonStyle(.plain).help(muted ? "Text only (tap to hear replies)" : "Replies are spoken (tap for text only)")
            .accessibilityLabel(muted ? "Text only. Tap to hear replies" : "Replies are spoken. Tap for text only")
        }
        .padding(.horizontal, 22).padding(.vertical, 16)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(listening ? Theme.teal.opacity(0.45) : .white.opacity(0.1)))
        .frame(maxWidth: HomeView.contentWidth)
        .padding(.horizontal, sidePadding)
        .animation(.easeOut(duration: 0.2), value: listening)
        .animation(.easeOut(duration: 0.2), value: app.isBusy)
    }

    /// The live transcript in the box: one line to start, growing with what
    /// you say. Past about fourteen lines the oldest words slide off the top.
    private var heard: some View {
        let words = app.voice.partialTranscript
        let shown = words.count > 1400 ? "…" + words.suffix(1400) : words
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "waveform").font(.system(size: 13)).foregroundStyle(Theme.violet)
                .symbolEffect(.variableColor.iterative, options: .repeating)
            Text(words.isEmpty ? "Listening…" : shown)
                .font(Theme.rounded(15)).lineSpacing(4)
                .foregroundStyle(words.isEmpty ? Theme.faint : Theme.soft)
                .lineLimit(14).truncationMode(.head)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

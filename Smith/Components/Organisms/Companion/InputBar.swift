import SwiftUI
import SmithCore

/// The typing box: a dark pill with one round button, Stop while Smith is answering and Send
/// while there is something to send. In a chat the orb sits to its right: he is the microphone.
struct InputBar: View {
    @Environment(AppModel.self) private var app
    @Binding var text: String
    let prompt: String
    var sidePadding: CGFloat = 40
    /// In a chat the orb sits here; on the home screen the large one in the middle is used.
    /// (Not used for now: in a chat Smith sits beside his current bubble instead.)
    var showsOrb = false
    /// A mic button in the box (in a chat, where the orb is beside Smith's bubble).
    var showsMic = false
    /// The colour of the send and talk buttons.
    var accent: Color? = nil
    /// Smaller text and padding, for the chat panel.
    var compact = false
    let onSend: () -> Void
    @FocusState private var typing: Bool
    /// Shift-Return was pressed: the newline it types is meant, not a send.
    @State private var newlineAllowed = false

    var body: some View {
        let listening = app.voice.state == .listening
        HStack(alignment: .bottom, spacing: 12) {
            pill(listening: listening)
            // The orb draws its glow and rings beyond its own size: held to one line of the box,
            // so the two sit level (and it stays by the last line as the box grows)
            if showsOrb { TalkOrb(size: Self.orbSize).frame(width: Self.orbSize + 6, height: Self.pillHeight).transition(.opacity) }
        }
        .frame(maxWidth: HomeView.contentWidth)
        .padding(.horizontal, sidePadding)
        .animation(.easeOut(duration: 0.2), value: listening)
        .animation(.easeOut(duration: 0.2), value: answering)
    }

    /// Thinking or speaking: what Stop is for. While he listens, the box is simply waiting for them.
    private var answering: Bool { app.brain.isThinking || app.voice.state == .speaking }

    private func pill(listening: Bool) -> some View {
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
                    .textFieldStyle(.plain).font(Theme.rounded(compact ? 15 : 17)).foregroundStyle(Theme.soft)
                    .lineSpacing(4).lineLimit(1...16)
                    .focusEffectDisabled()
                    .focused($typing)
                    .frame(minHeight: Self.buttonSize)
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
                    .onChange(of: text) { previousText, typedText in
                        if newlineAllowed { newlineAllowed = false; return }
                        guard typedText.count == previousText.count + 1, typedText.filter({ $0 == "\n" }).count > previousText.filter({ $0 == "\n" }).count else { return }
                        text = previousText
                        onSend()
                    }
                    #endif
            }
            // One round button: Stop while he thinks or speaks (Esc does the same, and
            // stops listening too), Send while there are words in the box
            if answering {
                roundButton("stop.fill", Theme.rose, "Stop") { app.stopAll() }.help("Stop (Esc)")
            } else if !listening, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                roundButton("arrow.up", accent ?? Theme.teal, "Send", action: onSend).help("Send")
            } else if showsMic {
                // In a chat Smith sits beside his bubble, not by the box: the mic is here.
                // While listening, a tap sends what was heard (a pause does too)
                roundButton(listening ? "arrow.up" : "mic.fill", accent ?? Theme.planAccent, listening ? "Send what you said" : "Talk") {
                    app.orbTapped()
                }
                .help(listening ? "Send what you said" : "Talk to \(app.store.settings.name)")
            }
        }
        .padding(.leading, compact ? 16 : 22).padding(.trailing, compact ? 8 : 12).padding(.vertical, compact ? 6 : 11)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(listening ? Theme.teal.opacity(0.45) : .white.opacity(0.1)))
    }

    static let buttonSize: CGFloat = 32
    /// One line of the box, top to bottom: the orb beside it is centred on this.
    static let pillHeight: CGFloat = buttonSize + 22
    static let orbSize: CGFloat = 44

    private func roundButton(_ symbol: String, _ color: Color, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                .frame(width: Self.buttonSize, height: Self.buttonSize)
                .background(color, in: Circle())
        }
        .buttonStyle(.tap).accessibilityLabel(label).transition(.opacity)
    }

    /// The live transcript in the box: one line to start, growing with what
    /// you say. Past about fourteen lines the oldest words slide off the top.
    private var heard: some View {
        let words = app.voice.partialTranscript
        let shown = words.count > 1400 ? "…" + words.suffix(1400) : words
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "waveform").font(.system(size: 13)).foregroundStyle(Theme.planAccent)
                .symbolEffect(.variableColor.iterative, options: .repeating)
            Text(words.isEmpty ? "Listening…" : shown)
                .font(Theme.rounded(15)).lineSpacing(4)
                .foregroundStyle(words.isEmpty ? Theme.faint : Theme.soft)
                .lineLimit(14).truncationMode(.head)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: Self.buttonSize)
    }
}

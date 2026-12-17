import SwiftUI
import SmithCore

/// The colours of the name tag's states: voice on, speaking, muted.
enum NameTagStyle {
    static let voiceOn = Color(red: 0.30, green: 0.82, blue: 0.47)
    static let speaking = Theme.violet
    static let muted = Color(red: 0.98, green: 0.58, blue: 0.24)
    static let outline = Color.white.opacity(0.22)
    static let height: CGFloat = 28
}

/// The companion's name tag under its orb: an outlined capsule holding the speaker (mute toggle),
/// a thin divider and the name with its caret, which opens the chat (the caret turns down while
/// it is open). Under it, a coloured dot and a line saying how replies come: by voice, being
/// spoken now, or muted and in text.
struct CompanionNamePill: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 6) {
            tag
            statusLine
        }
        .fixedSize()
    }

    private var companionName: String { CompanionName.resolved(app.store.settings.name) }
    private var isMuted: Bool { app.store.settings.muted }
    private var isSpeaking: Bool { app.voice.state == .speaking }

    private var tag: some View {
        HStack(spacing: 0) {
            speakerButton
            Rectangle().fill(NameTagStyle.outline).frame(width: 1, height: 16)
            nameButton
        }
        .padding(3)
        .frame(height: NameTagStyle.height)
        .overlay(Capsule().stroke(NameTagStyle.outline, lineWidth: 1))
        // Where the chat panel hangs from, wherever the tag is on the screen
        .onGeometryChange(for: CGRect.self) { proxy in proxy.frame(in: .global) } action: { frame in
            app.nameTagFrame = frame
        }
    }

    private var speakerButton: some View {
        Button { app.setMuted(!isMuted) } label: {
            Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isMuted ? NameTagStyle.muted : Theme.soft)
                .frame(width: 22, height: 22)
                .background(isMuted ? NameTagStyle.muted.opacity(0.18) : Color.clear, in: Circle())
                .padding(.trailing, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .accessibilityLabel(isMuted ? "Unmute \(companionName)" : "Mute \(companionName)")
        .help(isMuted ? "\(companionName) is muted: replies are text only" : "Mute \(companionName)")
    }

    private var nameButton: some View {
        let isOpen = app.showChat
        return Button { app.showChat ? app.leaveConversationOpen() : (app.showChat = true) } label: {
            HStack(spacing: 4) {
                Text(verbatim: companionName).font(Theme.openSans(13, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                if app.brain.isThinking {
                    ThinkingDots().scaleEffect(0.6).frame(width: 16, height: 10)
                } else {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.soft)
                }
            }
            .padding(.horizontal, 9).frame(height: 22)
            .background(isOpen ? Color.white.opacity(0.16) : Color.clear, in: Capsule())
            .padding(.leading, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .accessibilityLabel(isOpen ? "Close the chat with \(companionName)" : "Open the chat with \(companionName)")
    }

    private var statusLine: some View {
        let (color, words): (Color, String) =
            isMuted ? (NameTagStyle.muted, "Muted, replies in text")
            : isSpeaking ? (NameTagStyle.speaking, "\(companionName) is speaking")
            : (NameTagStyle.voiceOn, "Voice on")
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(words).font(Theme.openSans(11)).foregroundStyle(Theme.dim).lineLimit(1)
        }
        .animation(.easeOut(duration: 0.2), value: words)
        .accessibilityElement(children: .combine)
    }
}

/// The orb with its name tag under it, a little apart. The tag is centred under the orb and may be
/// wider than it without pushing anything around it.
struct CompanionOrbWithName: View {
    let size: CGFloat
    /// The room between the orb and its name tag.
    static let gapUnderOrb: CGFloat = 18

    var body: some View {
        VStack(spacing: Self.gapUnderOrb) {
            TalkOrb(size: size).frame(width: size, height: size)
            CompanionNamePill().frame(width: size)
        }
    }
}
